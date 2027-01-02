import "dart:async";

import "package:collection/collection.dart";

import "../chat_log.dart";
import "../models.dart";
import "../project_settings.dart" show OmadaOrdering;
import "../prompt_library.dart" show nameOf;
import "../reaction.dart" show Reactions;
import "../system_notification.dart" show isNotice;
import "room_host.dart";
import "room_log.dart";
import "room_view.dart";
import "schedule.dart";
import "sitting.dart";
import "turn.dart";

/// Who has the floor next: what is said waits here for its turn, and a
/// finished reply hands the floor to whoever it named. [Schedule] is the order,
/// with no I/O; this is the room around it. See "The schedule is the room's
/// order of speaking" in `packages/entoli_core/lib/model/room/AGENTS.md`.
final class Floor {
  Floor(
    this._view,
    this._log,
    this._turns,
    this._settings, {
    required this._open,
    required this._unsent,
  });

  final RoomView _view;
  final RoomLog _log;
  final Turns _turns;
  final RoomSettings _settings;

  /// Open a turn on a prompt, for the member the schedule gave it to.
  final Future<void> Function(Message prompt, {String? member, int generation})
  _open;

  /// [says] are on the log with nothing to answer them.
  final void Function(List<Message> says) _unsent;

  final _schedule = Schedule();
  var _sitting = Sitting();
  var _holds = 0;
  var _compactingHolds = 0;
  Completer<void>? _freed;

  /// The sitting what is seated or said now belongs to.
  Sitting get sitting => _sitting;

  /// Runs [work] with the floor held: what is said meanwhile waits on the log
  /// and in the tray, and its turn opens once nothing holds the floor. Holds
  /// nest, so work queued behind other work keeps the floor between them.
  /// A [compacting] hold is published as [ChatViewState.compacting]; the
  /// rest, such as deciding whether to compact, are too brief to draw.
  Future<T> holdWhile<T>(
    Future<T> Function() work, {
    bool compacting = false,
  }) async {
    _holds++;
    if (compacting && _compactingHolds++ == 0) _view.showCompacting(true);
    try {
      return await work();
    } finally {
      final compacted = compacting && --_compactingHolds == 0;
      if (--_holds == 0) {
        // Seats the first waiting turn before it awaits anything, so [free]
        // completes on a room already running it, and the release is shown
        // with it rather than as an idle moment before.
        unawaited(dispatchUnlessWaveRuns());
        _freed?.complete();
        _freed = null;
      }
      if (compacted) _view.showCompacting(false);
    }
  }

  /// Completes once nothing holds the floor and what waited for it has had
  /// its turn opened.
  Future<void> get free =>
      isHeld ? (_freed ??= Completer<void>()).future : Future<void>.value();

  /// Whether something holds the floor: no turn opens until it lets go.
  bool get isHeld => _holds > 0;

  /// [say] with the routing record it lands on the log with.
  Message stamped(Message say) {
    final chat = _view.chat;
    return chat == null
        ? say
        : say.copyWith(addressees: _settings.rosterOf(chat).addressees(say));
  }

  /// Says [say] as its own turn, now or in its turn, for what does not steer a
  /// running turn.
  Future<void> sayInTurn(Chat chat, Message say) =>
      _view.isRunning || isHeld ? sayLater(stamped(say)) : sayNow(chat, say);

  /// Schedules a say made while nothing runs and runs what it addresses, one
  /// turn per member.
  Future<void> sayNow(Chat chat, Message say) async {
    _schedule.addPrompt(_settings.rosterOf(chat).mentioned(say), say);
    await _dispatch();
  }

  /// Says [say] behind whatever runs: on the log at once, answered when the
  /// room's order reaches it. Completes once the room has decided about it —
  /// its turn has opened, or it waits in the schedule.
  Future<void> sayLater(Message say) async {
    await queue([say]);
    await dispatchUnlessWaveRuns();
  }

  /// Puts [says] on the log and in the schedule for whoever each addressed when
  /// it was said. Said while the floor is held, they keep it held until they
  /// are scheduled, so [free] does not complete with them still being written.
  Future<void> queue(List<Message> says) =>
      isHeld ? holdWhile(() => _queue(says)) : _queue(says);

  Future<void> _queue(List<Message> says) async {
    final sitting = _sitting;
    await land(says);
    if (_view.chat == null) return;
    // Stopped while they were written: they stay on the log, unsent.
    if (sitting.isStopped) return _unsent(says);
    for (final say in says) {
      _schedule.addPrompt([for (final a in say.addressees) ?nameOf(a)], say);
    }
    _showQueued();
  }

  /// Put [says] on the log with nothing to answer them.
  Future<void> landUnsent(List<Message> says) async {
    await land(says);
    _unsent(says);
  }

  /// Puts [says] on the log and on screen, after whatever is there; state is
  /// re-read after the write.
  Future<void> land(List<Message> says) async {
    await _log.append(recordsOf(says));
    _show(says);
  }

  /// Puts [exchanges] no turn made on screen and on the log, each reply closed
  /// as a turn closes one; shown before they are written, so a turn opening
  /// meanwhile follows them.
  Future<void> landAnswered(
    List<({Message say, Message reply})> exchanges,
  ) async {
    _show([
      for (final (:say, :reply) in exchanges) ...[say, reply],
    ]);
    _view.updateChat((chat) => chat.copyWith(unfinished: false, cutOff: false));
    await _log.append([
      for (final (:say, :reply) in exchanges) ...[
        ...recordsOf([say, reply]),
        ChatRecord.turnEnd(messageId: reply.id, reason: TurnEnd.done),
      ],
    ]);
  }

  void _show(List<Message> landed) => _view.updateChat(
    (chat) => chat.copyWith(
      messages: [...chat.messages, ...landed],
      state: chat.state.copyWith(updatedAt: DateTime.now()),
    ),
  );

  /// Take the say [id] off the schedule; false where its turn has opened.
  bool drop(String id) {
    final dropped = _schedule.dropPrompt(id);
    if (dropped) _showQueued();
    return dropped;
  }

  /// [turn] no longer speaks.
  void turnEnded(Turn turn) =>
      _schedule.finished(turn.replyId, turn.generation);

  /// The room is let go or started over: nothing waits any more.
  void clear() {
    _schedule.clear();
    _showQueued();
  }

  /// The room is stopped, at once and not as its turns end; what is said from
  /// here is the next sitting's.
  void stop(Stop how) {
    _sitting.stop(how);
    _sitting = Sitting();
    _dropWaiting();
  }

  /// A turn failed: what waited behind it is not said.
  void turnFailed() => _dropWaiting();

  void _dropWaiting() {
    final waited = _schedule.clear();
    _showQueued();
    // A say a seated turn answers is answered at that turn's end.
    _unsent([
      for (final say in waited)
        if (_turns.answering(say.id) == null) say,
    ]);
  }

  /// A turn has ended: the room may hand off. [own] is its reply where it
  /// ended `done`; under the wave orderings a reply that finishes while a
  /// sibling speaks is parked.
  Future<void> settle(String? own) async {
    if (_turns.isNotEmpty && _ordering.waitsForWave) {
      if (own != null) _schedule.park(own);
      return;
    }
    final chat = _view.chat;
    if (chat == null) return;
    // Every reply the wave finished hands off, in order, or none where the
    // turn ending it did not end `done`. What a prior wave parked is drained
    // here too, rather than stranded when the user flips the ordering
    // mid-round.
    final handingOff = _schedule.settle(own);
    if (own != null && !_view.isClosed) {
      for (final id in handingOff) {
        final reply = chat.messages.firstWhereOrNull((m) => m.id == id);
        if (reply != null) _handOff(chat, reply);
      }
    }
    await _dispatch();
  }

  /// Runs what waits, unless a wave is still speaking.
  Future<void> dispatchUnlessWaveRuns() async {
    if (_view.isClosed || _view.chat == null) return;
    if (_turns.isNotEmpty && _ordering.waitsForWave) return;
    await _dispatch();
  }

  /// What a finished reply hands the floor to: the members its closing stamp
  /// names, one generation on.
  void _handOff(Chat chat, Message reply) => _schedule.addHandoff(
    [for (final a in reply.addressees) ?nameOf(a)],
    reply,
    generation: _schedule.generationOf(reply.id),
    thread: chat.messages,
  );

  /// Run what the schedule may run now, through the room's ordering; nothing
  /// while the floor is held.
  Future<void> _dispatch() async {
    if (isHeld) return;
    await _schedule.dispatch(
      ordering: () => _ordering,
      cap: () => _settings.maxGenerations(_view.chat?.state.project),
      busy: () => _turns.speaking,
      run: (member, item) {
        // Off the schedule already, and on the page from here.
        _showQueued();
        return _open(item.prompt, member: member, generation: item.generation);
      },
    );
  }

  /// Shows what the user said that waits for its turn; what the room says in
  /// its own name waits unseen.
  void _showQueued() {
    if (_view.isClosed) return;
    final queued = [
      for (final say in _schedule.waiting)
        if (say.isPrompt &&
            say.sender == null &&
            !isNotice(say) &&
            !say.parts.any((p) => p is IntegrationAnswerPart))
          say,
    ];
    if (queued.isEmpty && _view.state.queued.isEmpty) return;
    _view.show(_view.state.copyWith(queued: queued));
  }

  OmadaOrdering get _ordering => _settings.ordering(_view.chat?.state.project);
}
