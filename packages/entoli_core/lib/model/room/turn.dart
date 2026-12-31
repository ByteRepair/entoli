import "dart:async";

import "package:collection/collection.dart";

import "../agent_backend.dart";
import "../chat_log.dart";
import "../delegation.dart" show waitsOn;
import "../l10n/translation.dart" show Verbatim;
import "../log.dart";
import "../models.dart";
import "../turn_recorder.dart";
import "agent.dart";
import "room_log.dart";
import "room_state.dart" show CompactionFailed;
import "room_view.dart";
import "sitting.dart";

/// The wait before automatic retry round [round] (from 0), cut short when
/// [stopped] completes.
typedef Backoff = Future<void> Function(int round, Future<void> stopped);

/// 1s doubling to a 30s cap, ended the moment the turn is stopped so no timer
/// outlives the turn it was for.
Future<void> exponentialBackoff(int round, Future<void> stopped) {
  final waited = Completer<void>();
  final timer = Timer(
    Duration(seconds: (1 << round).clamp(1, 30)),
    waited.complete,
  );
  stopped.whenComplete(() {
    timer.cancel();
    if (!waited.isCompleted) waited.complete();
  });
  return waited.future;
}

/// How a retryable failure is carried on from: how many automatic retry
/// rounds a turn gets and the wait before each. See "Automatic retry rounds" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
class RetryPolicy {
  const RetryPolicy({required this.rounds, this.wait = exponentialBackoff});

  /// A failure is the outcome: nothing is tried again.
  const RetryPolicy.none() : this(rounds: 0);

  final int rounds;
  final Backoff wait;
}

/// What a turn asks of the room it runs in.
abstract interface class TurnRoom {
  RoomView get view;
  RoomLog get log;

  /// Read at each failure, so a settings edit reaches the next one.
  RetryPolicy get retry;

  /// Who [turn]'s reply hands the floor to, read off the parts it ends on.
  List<String> routeOf(Turn turn);

  /// A turn read something said to it, so less is waiting to be read.
  void steerRead();

  void goalMoved(Turn turn, GoalEvent event);

  void planMoved(Turn turn, PlanEvent event);

  /// [turn] is over, written down, with [reason] — null where it was
  /// interrupted and its log left open.
  Future<void> ended(Turn turn, TurnEnd? reason);
}

/// One participant's turn, from the moment its reply opens to its true end:
/// it hears what the participant answers, writes it down, and ends when its
/// [Sitting] is stopped. What it keeps is its own — recorder, retry rounds —
/// so a second turn runs beside it without reaching across.
final class Turn {
  Turn(
    this._room, {
    required this.replyId,
    required this.agent,
    required this.answers,
    required this.sitting,
    this.generation = 0,
  }) {
    _recorder = TurnRecorder(
      append: _room.log.append,
      onParts: (parts) =>
          _view.updateMessage(replyId, (m) => m.copyWith(parts: parts)),
    )..open(replyId);
  }

  final TurnRoom _room;
  RoomView get _view => _room.view;

  final String replyId;

  /// What the reply answers — a say, or the reply that handed off to it:
  /// what a stop held for a say, and whoever asked with it, find it by.
  final String? answers;

  final Sitting sitting;

  final Agent agent;

  /// The dispatch wave this turn belongs to: zero for the user's own, one
  /// and up for what agents handed to each other.
  final int generation;

  /// What the user says to this turn while it runs. Open across retry
  /// rounds, closed by the room at the turn's true end.
  final SteerInbox steers = SteerInbox();

  late final TurnRecorder _recorder;
  StreamSubscription<AgentEvent>? _listening;
  final _done = Completer<TurnEnd?>();
  Future<void>? _finishing;

  /// Its calls to sub-agents, by id.
  final _delegations = <String>{};

  /// Whether the last failure may pass.
  bool _retryable = false;
  int _retryRound = 0;

  /// The first line of the turn's last failure, for the retry row and the
  /// failure notification.
  String get errorLine => _errorLine;
  String _errorLine = "";

  List<MessagePart> get parts => _recorder.parts;

  /// Completes at the turn's true end — across retry rounds, one completion.
  Future<TurnEnd?> get done => _done.future;

  /// Stopped with its sitting: a turn is stopped no other way.
  bool get isStopped => sitting.isStopped;

  /// Write [records] — the say and the empty reply the turn opens with —
  /// behind [after], so a stop landing meanwhile closes the turn after its
  /// opening rather than above it.
  Future<void> open(List<ChatRecord> records, {Future<void>? after}) =>
      _recorder.writeAfter(after, records);

  /// Hand [say] to the participant and hear the answer. [history] ends
  /// before it. Completes at once, or at the turn's end where it was stopped
  /// before its model was asked.
  Future<void> answer(
    Message say, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    required bool replaces,
    required bool mayDecline,
  }) => _begin(
    () => agent.take(
      say,
      history: history,
      compactions: compactions,
      replaces: replaces,
      mayDecline: mayDecline,
      steers: steers,
    ),
  );

  /// Carry the reply on from what the conversation holds of it: the user's
  /// Continue, and every retry round, so there is one carry-on mechanism.
  /// Completes as [answer] does.
  Future<void> carryOn() async {
    final chat = _view.chat;
    final reply = chat?.messages.firstWhereOrNull((m) => m.id == replyId);
    // A deleted chat has nothing to carry on, and its turn is over.
    if (chat == null || reply == null) return _room.ended(this, null);
    _view.show(_view.state.copyWith(clearRetry: true, clearStatus: true));
    _finishing = null;
    _recorder.open(replyId, existing: reply.parts);
    await _begin(
      () => agent.carryOn(
        history: chat.messages,
        compactions: chat.compactions,
        steers: steers,
      ),
    );
  }

  /// Run [work] in the participant's place: a callback's turn, which ends
  /// with what the callback wrote rather than with an event stream. [work]
  /// answers why it failed, or null.
  Future<void> runInstead(Future<String?> Function() work) async {
    try {
      final failure = await work();
      if (failure != null && !_view.isClosed) _failed(ErrorEvent(failure));
    } catch (e, trace) {
      logFailure("chat", "a callback's turn failed", e);
      _failed(ErrorEvent("$e", trace: "$trace"));
    } finally {
      // Unconditional, like a stream's end: a turn disposed mid-run still
      // writes its `turnEnd` rather than reading as killed.
      await finish();
    }
  }

  /// The banner [approvalId] was answered: part of the turn's record, so a
  /// reload draws what was asked and what was answered.
  void recordApproval(String approvalId, String answer) =>
      _recorder.recordApprovalAnswer(approvalId, answer);

  /// Its opening could not be written: it ends as a failure, never begun.
  Future<void> failOpening(Object e) {
    _failed(ErrorEvent("$e"));
    return finish();
  }

  /// The turn is over when it has been written, not when the last event
  /// arrives. Whoever lands first drives the finish and the rest await it, so
  /// a stop during a retry's backoff resolves at the true end.
  Future<void> finish() => _finishing ??= _close();

  /// The room has put the turn away: whoever awaits [done] hears [reason].
  void announce(TurnEnd? reason) => _done.complete(reason);

  /// The room's holder is gone: stop listening, and let the recorder go.
  void dispose() {
    _listening?.cancel();
    _recorder.dispose();
  }

  /// Stopped as it begins — a stop held for the say it answers — the model
  /// is never asked.
  Future<void> _begin(Stream<AgentEvent> Function() ask) async {
    if (isStopped) return finish();
    _listening = ask().listen(_hear, onDone: finish, onError: _threw);
  }

  void _hear(AgentEvent event) {
    if (_view.chat == null) return;
    if (event case ToolCallEvent(:final call) when waitsOn(call) != null) {
      _delegations.add(call.id);
    }
    // A sub-agent's call, cut off by the app's going: left unanswered, so
    // Continue carries the sub-agent on rather than reading it as over.
    if (event case ToolResultEvent(:final result)
        when sitting.stopped == Stop.interrupt &&
            _delegations.contains(result.callId)) {
      return;
    }

    _recorder.handle(event);
    switch (event) {
      // What the recorder already turned into parts. Listed rather than
      // defaulted, so a new kind of event has to be decided about here too.
      case ResponseStart():
      case TextDelta():
      case ReasoningDelta():
      case ReasoningEnd():
      case ToolCallEvent():
      case ArtifactEvent():
      case SkillInstallEvent():
      case IntegrationRequestEvent():
      case ImageEvent():
      case InstructionsReadEvent():
      case StepLimitEvent():
      case InfoEvent():
        break;
      case SteerEvent():
        _room.steerRead();
      case ToolResultEvent():
      case ShellRunEvent():
        // The pair completing is the live block's end: the result and the
        // run part are what the conversation keeps of the output from here.
        _view.printing(replyId, null);
      case ShellOutputEvent(:final text):
        _view.printing(replyId, text);
      case ErrorEvent():
        _noteFailure(event);
      // What is still buffered was said before the review or the tool that
      // moved the work, so it is a part the mark stands after.
      case GoalEvent():
        _recorder.flushDeltas();
        _room.goalMoved(this, event);
      case PlanEvent():
        _recorder.flushDeltas();
        _room.planMoved(this, event);
      case CompactionEvent(:final summary, :final chatTokens, :final reason):
        if (summary == null) {
          _view.compactionFailed(CompactionFailed(Verbatim(reason!)));
        } else {
          _compacted(summary, chatTokens);
        }
      case ContextEvent(
        :final usage,
        :final provider,
        :final model,
        :final outputTokens,
      ):
        // What the close will write, on screen before it does.
        _view.updateMessage(
          replyId,
          (m) => m
              .copyWith(context: usage)
              .withUsage(provider, model, outputTokens),
        );
      case ApprovalRequestEvent(:final approval):
        _view.asked(replyId, approval);
      case QuestionRequestEvent(:final request):
        _view.questioned(replyId, request);
      case RetryEvent(:final attempt, :final message):
        _view.show(
          _view.state.copyWith(retry: "Attempt $attempt failed: $message"),
        );
      case StatusEvent(:final label):
        _view.status(label);
      case DoneEvent(:final aborted):
        if (aborted) _recorder.outcome ??= TurnEnd.aborted;
        _view.printing(replyId, null);
        finish();
    }
  }

  void _threw(Object e, StackTrace trace) {
    _failed(ErrorEvent("$e", trace: "$trace"));
    finish();
  }

  /// A failure the turn itself raises rather than hears: written into the
  /// reply as one the agent reported would be.
  void _failed(ErrorEvent failure) {
    _recorder.handle(failure);
    _noteFailure(failure);
  }

  void _noteFailure(ErrorEvent failure) {
    _retryable = failure.retryable;
    _errorLine = failure.message.split("\n").first;
  }

  /// A compaction the agent took inside its turn: the marker on the log, and
  /// the summary the chat draws while the turn goes on. The record goes through
  /// the recorder's queue — behind the parts it covers — and not through
  /// `ChatRepository.appendCompaction`, whose re-thread resets the backend's
  /// session, the one this turn is holding.
  void _compacted(String summary, int chatTokens) {
    final chat = _view.chat;
    if (chat == null) return;
    // What is still buffered was said by the response that just ended, so it
    // belongs to the span the summary replaces rather than after it.
    _recorder.flushDeltas();
    _recorder.checkpoint();
    final marker = ConversationCompaction(
      upToMessageId: replyId,
      summary: summary,
      chatTokens: chatTokens,
      coveredParts: _recorder.parts.length,
    );
    unawaited(_recorder.write([ChatRecord.compactionOf(marker)]));
    _view.compactionFailed(null);
    // One marker per boundary, as a replay keys them: a second cut inside the
    // same reply replaces the first.
    _view.updateChat(
      (c) => c.copyWith(
        compactions: [
          ...c.compactions.where(
            (m) => m.upToMessageId != marker.upToMessageId,
          ),
          marker,
        ],
      ),
    );
  }

  Future<void> _close() async {
    _listening?.cancel();
    _listening = null;
    final reason = await _writeEnd();
    // The policy is read only for a failure that may pass: a turn ending any
    // other way may be ending in a room already let go.
    if (reason == TurnEnd.error && _retryable) {
      final retry = _room.retry;
      if (_retryRound < retry.rounds) return _retry(retry);
    }
    await _room.ended(this, reason);
  }

  /// Close the reply on the log. The terminal record is the point: a log
  /// whose last message has none was being written when the process died,
  /// which is exactly what an interruption leaves — null, and no record.
  Future<TurnEnd?> _writeEnd() async {
    if (sitting.stopped == Stop.interrupt) {
      await _recorder.interrupt();
      return null;
    }
    if (sitting.stopped == Stop.abort) _recorder.outcome = TurnEnd.aborted;
    // A banner left outstanding was answered deny on the turn's way out —
    // the backend completes it as one — and the record says so.
    for (final approval in _view.state.approvals[replyId] ?? const []) {
      _recorder.recordApprovalAnswer(approval.id, "deny");
    }
    _recorder.flushDeltas();
    final to = _recorder.outcome == null
        ? _room.routeOf(this)
        : const <String>[];
    final reason = await _recorder.close(addressees: to);
    // The routing the close wrote, on the reply in memory too, so the next
    // dispatch's history words it the way a reload would.
    if (to.isNotEmpty) {
      _view.updateMessage(replyId, (m) => m.copyWith(addressees: to));
    }
    return reason;
  }

  /// A retryable failure is a blip: wait out the backoff, then carry on as
  /// Continue would. The turn stays the room's across the retry rounds, so
  /// whoever awaits [done] gets one completion. A stop ends the wait at once.
  Future<void> _retry(RetryPolicy retry) async {
    final retryRound = _retryRound++;
    if (_view.isClosed) return;
    _view.show(
      _view.state
          .withoutTurn(replyId)
          .copyWith(
            retry: "Retrying ($_retryRound/${retry.rounds}) — $_errorLine",
          ),
    );
    await Future.any([
      retry.wait(retryRound, sitting.whenStopped),
      sitting.whenStopped,
    ]);
    if (isStopped) return _room.ended(this, await _stoppedWaiting());
    if (_view.isClosed) return;
    await carryOn();
  }

  /// A stop during the wait is the turn's ending. The failure closed the
  /// reply as an error, which a reload would offer to carry on; one the
  /// user stopped is closed again as stopped, the last record standing.
  Future<TurnEnd?> _stoppedWaiting() async {
    if (sitting.stopped == Stop.interrupt) return null;
    await _room.log.append([
      ChatRecord.turnEnd(messageId: replyId, reason: TurnEnd.aborted),
    ]);
    return TurnEnd.aborted;
  }
}

/// The turns in flight, by the reply each writes.
///
/// Invariant: a participant has at most one.
final class Turns {
  final _byReply = <String, Turn>{};

  bool get isEmpty => _byReply.isEmpty;
  bool get isNotEmpty => _byReply.isNotEmpty;
  List<Turn> get all => [..._byReply.values];

  /// Pre: [turn]'s agent has no turn in flight.
  void seat(Turn turn) {
    assert(of(turn.agent.handle) == null, "an agent has one turn in flight");
    _byReply[turn.replyId] = turn;
  }

  void leave(Turn turn) => _byReply.remove(turn.replyId);

  Turn? operator [](String replyId) => _byReply[replyId];

  /// The turn [handle] is speaking in.
  Turn? of(String handle) =>
      _byReply.values.firstWhereOrNull((t) => t.agent.handle == handle);

  /// The turn answering the say [sayId].
  Turn? answering(String sayId) =>
      _byReply.values.firstWhereOrNull((t) => t.answers == sayId);

  Set<String> get speaking => {
    for (final turn in _byReply.values) turn.agent.handle,
  };

  /// What was said to the running turns that none has read yet, read off
  /// the inboxes rather than kept beside them.
  List<Message> get steering => [
    for (final turn in _byReply.values) ...turn.steers.pending,
  ];

  Message? withdrawSteer(String id) =>
      _byReply.values.map((t) => t.steers.withdraw(id)).nonNulls.firstOrNull;

  /// The turn whose inbox still holds the steer [id]; null where none does.
  Turn? holdingSteer(String id) =>
      _byReply.values.firstWhereOrNull((t) => t.steers.holds(id));

  /// Completes with the last [TurnEnd] when every turn in flight now is over
  /// — a fan-out settles as one. Null where nothing is running.
  Future<TurnEnd?>? get done => isEmpty
      ? null
      : Future.wait([
          for (final turn in _byReply.values) turn.done,
        ]).then((ends) => ends.lastOrNull);
}
