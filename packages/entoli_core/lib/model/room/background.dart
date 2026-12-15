import "dart:async";

import "package:collection/collection.dart";

import "../agent_backend.dart" show ConversationRef;
import "../background_report.dart";
import "../chat_repository.dart";
import "../models.dart";
import "../shell_job.dart" show ChatShellJobs, ShellJob;
import "../sub_agents.dart";
import "room_view.dart";

/// What the conversation left running — background jobs, sub-agents — listed
/// on screen while it runs, and told to the agent when it ends with nobody
/// looking. See "When a turn is over" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
///
/// A turn running now reads a report on its next tool result; between turns
/// nothing would, so the report starts a turn of its own, said as the app's
/// notification. One report is one wake, so a watcher that keeps dying
/// cannot loop.
final class Background {
  Background(
    this._conversation,
    ChatRepository repo,
    this._subAgents,
    this._view, {
    required this._loaded,
    required this._note,
    required this._wake,
  }) : _jobs = _conversation.isChat ? repo.jobsOf(_conversation.chatId) : null,
       _inbox = repo.inboxOf(_conversation) {
    _jobs?.jobs.addListener(list);
    _subAgents.running.addListener(list);
    _subAgents.approvals.addListener(_asked);
    _reports = _inbox.posted.listen(_reported);
    unawaited(_loaded.then((_) => _isLoaded = true));
  }

  /// How many turns reports may start before the user says something: what
  /// stops two conversations, or an agent and its own background work, waking
  /// each other for ever. Past it a report waits, read at the next step of
  /// the turn the user starts.
  static const maxWakesInARow = 25;

  /// Where the approvals the sub-agents ask for sit among the turns'.
  static const _subAgentsAsking = "sub-agents";

  final ConversationRef _conversation;
  final ChatSubAgents _subAgents;
  final RoomView _view;

  /// Null in a sub-agent's room, whose commands run one-shot.
  final ChatShellJobs? _jobs;
  final ChatInbox _inbox;
  late final StreamSubscription<void> _reports;

  final Future<void> _loaded;
  bool _isLoaded = false;

  /// Keep a call event on the log and on screen.
  final Future<void> Function(String callId, String kind, Json data) _note;

  /// Say [notification] to the room as the app's, starting a turn.
  final Future<void> Function(String notification) _wake;

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _nextWake != null;

  /// Show what is running now.
  void list() {
    if (_view.isClosed) return;
    _view.show(
      _view.state.copyWith(
        runningJobs: {
          for (final job in _jobs?.jobs.value ?? const <ShellJob>[])
            job.callId: job,
        },
        runningSubAgents: {
          for (final agent in _subAgents.running.value) agent.id: agent,
        },
      ),
    );
  }

  /// Wake the agent for the first report it has not heard, now the room is
  /// quiet. The rest wait for the end of that turn, which asks again; any
  /// its calls read are heard by then.
  void wakeIfQuiet() {
    if (_view.isRunning || _view.isClosed) return;
    final report = _nextWake;
    if (report == null) return;
    _inbox.told(report);
    unawaited(_wake(report.notification!));
  }

  void dispose() {
    _jobs?.jobs.removeListener(list);
    _subAgents.running.removeListener(list);
    _subAgents.approvals.removeListener(_asked);
    unawaited(_reports.cancel());
  }

  void _asked() {
    if (_view.isClosed) return;
    final asked = _subAgents.approvals.value;
    final others = {..._view.state.approvals}..remove(_subAgentsAsking);
    _view.show(
      _view.state.copyWith(
        approvals: {...others, if (asked.isNotEmpty) _subAgentsAsking: asked},
      ),
    );
  }

  /// Something a turn left running is over, likely between turns. A job's
  /// end is kept on the log and on screen at once, ahead of the backend
  /// dropping it from its list, so it is never read as neither running nor
  /// ended — and before the wake's turn reads it.
  Future<void> _reported(BackgroundReport report) async {
    if (report case JobReport(:final callId, :final end)) {
      await _note(callId, jobEndedEvent, end.toJson());
    } else if (!_isLoaded) {
      await _loaded;
    }
    wakeIfQuiet();
  }

  /// The first report no call carried to the agent, and that may wake it.
  /// Only a chat wakes: a sub-agent woken would answer nobody. Nor does one
  /// whose turn was cut off: a wake would end it, and the report waits for
  /// the turn Continue carries on.
  BackgroundReport? get _nextWake =>
      !_conversation.isChat ||
          (_view.chat?.cutOff ?? false) ||
          _wakesSinceUser >= maxWakesInARow
      ? null
      : _inbox.unheard.firstWhereOrNull((r) => r.notification != null);

  /// The wakes since anyone else last said something, read off the log so a
  /// room let go and opened again counts on from where it was.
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

typedef Json = Map<String, dynamic>;
