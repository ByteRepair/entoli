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
/// finished reply hands the floor to whoever it named. [Schedule] is the
/// order, with no I/O; this is the room around it — the log a say lands on,
/// the turns speaking now, and the settings read at each use. See "The
/// schedule is the room's order of speaking" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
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

  /// The sitting what is seated or said now belongs to.
  Sitting get sitting => _sitting;

  /// [say] with the routing record it lands on the log with.
  Message stamped(Message say) {
    final chat = _view.chat;
    return chat == null
        ? say
        : say.copyWith(addressees: _settings.rosterOf(chat).addressees(say));
  }

  /// Say [say] as its own turn: now where the room is idle, in its turn
  /// where it is not. For what does not steer a running turn — a reaction,
  /// an answer to the app's request, a say no turn took.
  Future<void> sayInTurn(Chat chat, Message say) =>
      _view.isRunning ? sayLater(stamped(say)) : sayNow(chat, say);

  /// Schedule a say made while nothing runs, and run what it addresses: one
  /// turn per member it names, through the room's ordering.
  Future<void> sayNow(Chat chat, Message say) async {
    _schedule.addPrompt(_settings.rosterOf(chat).mentioned(say), say);
    await _dispatch();
  }

  /// Say [say] behind whatever runs: on the log the moment it is said, and
  /// answered when the room's order reaches it. Completes once the room has
  /// decided about it — its turn has opened, or it waits in the schedule.
  Future<void> sayLater(Message say) async {
    await queue([say]);
    await dispatchUnlessWaveRuns();
  }

  /// Put [says] on the log and in the schedule, for whoever each addressed
  /// when it was said: the stamp is the room's answer, and is not re-read
  /// from the library while the room runs.
  Future<void> queue(List<Message> says) async {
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

  /// Put [says] on the log and on screen, after whatever is there. Nothing
  /// answers them unless they are also scheduled. State is re-read after the
  /// write, so what changed in flight is not reverted.
  Future<void> land(List<Message> says) async {
    await _log.append(recordsOf(says));
    _show(says);
  }

  /// Put [exchanges] no turn made on screen and on the log, each reply closed
  /// as a turn closes one. Shown before they are written, so a turn opening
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

  /// The room is stopped, at once and not as its turns end. Nothing that
  /// waited is said, and a pass still seating members seats no more. What
  /// is said from here is the next sitting's, so a second stop leaves a
  /// turn already stopped as the first one stopped it.
  void stop(Stop how) {
    _sitting.stop(how);
    _sitting = Sitting();
    _dropWaiting();
  }

  /// A turn failed: what waited behind it is not said, and no reply parked
  /// beside it hands off. The room goes on from there, its other turns too.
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
  /// ended `done` — nothing a failure leaves hands off. Under the wave
  /// orderings a reply that finishes while a sibling still speaks is parked,
  /// and hands off with the wave at the settle that ends it. Relay order has
  /// no such wait: the reply is this turn's own, and the per-member check at
  /// dispatch is what holds "one turn per member" against it.
  Future<void> settle(String? own) async {
    if (_turns.isNotEmpty && _ordering.waitsForWave) {
      if (own != null) _schedule.park(own);
      return;
    }
    final chat = _view.chat;
    if (chat == null) return;
    // Every reply the wave finished hands off, in the order they finished —
    // or none does, where the turn ending it did not end `done`. What a
    // prior wave parked is drained here too, rather than stranded when the
    // user flips the ordering mid-round.
    final handingOff = _schedule.settle(own);
    if (own != null && !_view.isClosed) {
      for (final id in handingOff) {
        final reply = chat.messages.firstWhereOrNull((m) => m.id == id);
        if (reply != null) _handOff(chat, reply);
      }
    }
    await _dispatch();
  }

  /// Run what waits, unless a wave is still speaking: under the wave
  /// orderings what waits sits in its member's queue until the settle that
  /// ends the wave. Relay drops the room's part of that rule and keeps the
  /// member's.
  Future<void> dispatchUnlessWaveRuns() async {
    if (_view.isClosed || _view.chat == null) return;
    if (_turns.isNotEmpty && _ordering.waitsForWave) return;
    await _dispatch();
  }

  /// What a finished reply hands the floor to: the members its closing stamp
  /// names, one generation past the turn that wrote it — the room's round,
  /// until the generation cap says the agents have had the floor long
  /// enough. A reply that named no one hands to no one: silence is nothing
  /// said, not a veto on what siblings handed off.
  void _handOff(Chat chat, Message reply) => _schedule.addHandoff(
    [for (final a in reply.addressees) ?nameOf(a)],
    reply,
    generation: _schedule.generationOf(reply.id),
    thread: chat.messages,
  );

  /// Run what the schedule may run now, through the room's ordering.
  Future<void> _dispatch() => _schedule.dispatch(
    ordering: () => _ordering,
    cap: () => _settings.maxGenerations(_view.chat?.state.project),
    busy: () => _turns.speaking,
    run: (member, item) {
      // Off the schedule already, and on the page from here.
      _showQueued();
      return _open(item.prompt, member: member, generation: item.generation);
    },
  );

  /// Show what the user said that waits for its turn. What the room says in
  /// its own name, a reaction or an answer to the app's request, waits
  /// unseen.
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
