import "dart:async";

import "package:collection/collection.dart";

import "../agent_backend.dart" show ConversationRef;
import "../background_report.dart";
import "../chat_repository.dart";
import "../models.dart";
import "../shell_job.dart" show ChatShellJobs, ShellJob;
import "../sub_agents.dart";
import "loading.dart";
import "room_view.dart";

/// What the conversation left running — background jobs, sub-agents — listed
/// on screen while it runs, and told to the agent when it ends with nobody
/// looking. Between turns a report starts a turn of its own; one report is one
/// wake, so a watcher that keeps dying cannot loop. See "When a turn is over"
/// in `packages/entoli_core/lib/model/room/AGENTS.md`.
final class Background {
  Background(
    this._conversation,
    ChatRepository repo,
    this._subAgents,
    this._view, {
    required this._loading,
    required this._note,
    required this._wake,
    required this._held,
  }) : _jobs = _conversation.isChat ? repo.jobsOf(_conversation.chatId) : null,
       _inbox = repo.inboxOf(_conversation) {
    _jobs?.jobs.addListener(list);
    _subAgents.running.addListener(list);
    _reports = _inbox.posted.listen(_reported);
  }

  /// How many turns reports may start before the user says something; past it
  /// a report waits.
  static const maxWakesInARow = 25;

  final ConversationRef _conversation;
  final ChatSubAgents _subAgents;
  final RoomView _view;

  /// Null in a sub-agent's room, whose commands run one-shot.
  final ChatShellJobs? _jobs;
  final ChatInbox _inbox;
  late final StreamSubscription<void> _reports;

  final Loading _loading;

  /// Keep a call event on the log and on screen.
  final Future<void> Function(
    String callId,
    String kind,
    Map<String, dynamic> data,
  )
  _note;

  /// Say [notification] to the room as the app's, starting a turn.
  final Future<void> Function(String notification) _wake;

  /// Whether the room's floor is held (`Floor.isHeld`): a wake then waits for
  /// it to be let go rather than sit unseen in the schedule, where a stop
  /// would drop it told.
  final bool Function() _held;

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _nextWake != null;

  /// Reports a stop left unheard: no wake talks over a stop, so they wait for
  /// the next turn's notes and no longer keep the room open.
  final _waived = <BackgroundReport>{};
  var _stopping = 0;
  var _opened = 0;

  /// How many turns have opened: [waiveSince] is given it from before a stop.
  int get opened => _opened;

  /// The room was stopped: what is unheard now wakes nobody, unless a turn
  /// opened since [opened] was read, which reads it.
  void waiveSince(int opened) {
    if (_opened == opened) _waived.addAll(_inbox.unheard);
  }

  /// Runs a stop's [windDown] with no wake meanwhile, then waives what is
  /// unheard, a report landing as the turns wound down too.
  Future<void> stopWhile(Future<void> Function() windDown) async {
    final since = _opened;
    _stopping++;
    try {
      await windDown();
    } finally {
      _stopping--;
      waiveSince(since);
    }
  }

  /// A turn opened and reads what is unheard at its next call; what it never
  /// reads may wake the room once it ends.
  void turnOpened() {
    _opened++;
    _waived.clear();
  }

  void list() {
    if (_view.isClosed) return;
    final jobs = _jobs?.jobs.value ?? const <ShellJob>[];
    final agents = _subAgents.running.value;
    _view.show(
      _view.state.copyWith(
        runningJobs: {for (final job in jobs) job.callId: job},
        runningSubAgents: {for (final agent in agents) agent.id: agent},
        actions: {
          for (final job in jobs) job.callId: ?_jobs?.actionOf(job.callId),
          for (final agent in agents)
            agent.callId: ?_subAgents.actionOf(agent.callId),
        },
      ),
    );
  }

  /// Wake the agent for the first report it has not heard, now the room is
  /// quiet; the rest wait for the end of that turn.
  void wakeIfQuiet() {
    if (_view.isRunning || _held() || _stopping > 0 || _view.isClosed) return;
    final report = _nextWake;
    if (report == null) return;
    _inbox.told(report);
    unawaited(_wake(report.notification!));
  }

  void dispose() {
    _jobs?.jobs.removeListener(list);
    _subAgents.running.removeListener(list);
    unawaited(_reports.cancel());
  }

  /// Something a turn left running is over, likely between turns; a job's end
  /// is kept on the log and on screen before the wake's turn reads it.
  Future<void> _reported(BackgroundReport report) async {
    if (report case JobReport(:final callId, :final end)) {
      await _note(callId, jobEndedEvent, end.toJson());
    } else if (_loading.pending case final loading?) {
      await loading;
    }
    wakeIfQuiet();
  }

  /// The first report no call carried to the agent and that may wake it; only
  /// a chat wakes — a sub-agent woken would answer nobody — and not while its
  /// turn is cut off.
  BackgroundReport? get _nextWake =>
      !_conversation.isChat ||
          (_view.chat?.cutOff ?? false) ||
          _wakesSinceUser >= maxWakesInARow
      ? null
      : _inbox.unheard.firstWhereOrNull(
          (r) => r.notification != null && !_waived.contains(r),
        );

  /// The wakes since anyone else last said something, read off the log so a
  /// reopened room counts on.
  int get _wakesSinceUser {
    var wakes = 0;
    for (final message
        in (_view.chat?.messages ?? const <Message>[]).reversed) {
      if (message.role != MessageRole.user) continue;
      if (message.sender != MessageSender.app) break;
      wakes++;
    }
    return wakes;
  }
}
