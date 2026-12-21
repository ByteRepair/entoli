import "dart:async";

import "../models.dart";
import "../project_settings.dart" show OmadaOrdering;

/// One item of the room's schedule: the message a participant has been
/// addressed to answer, and the dispatch wave it belongs to. Generation zero
/// is something said to the room — already on the log — and is uncapped; one
/// and up is a handoff, the reply that names the member, counted against the
/// cap.
class ScheduledItem {
  const ScheduledItem(this.prompt, {required this.generation, this.said = 0});

  final Message prompt;
  final int generation;

  /// When a user prompt was scheduled, against the others: a say naming
  /// several members waits in several queues under one count.
  final int said;

  bool get isHandoff => generation > 0;
}

/// The room's order of speaking: one FIFO per member of what they have been
/// addressed to run, the replies a wave parked until it settles, and how deep
/// each finished turn ran. No I/O — the room hands [dispatch] the one thing
/// that does any, opening a turn.
///
/// Invariant: a member holds at most one waiting handoff. A later reply naming
/// them replaces it rather than queueing a second turn, since the turn reads
/// the whole room up to the newest; without it a room whose members all name
/// each other fans out by the member count every wave, and the generation cap
/// bounds depth, not breadth.
class Schedule {
  final Map<String, List<ScheduledItem>> _queues = {};

  /// The replies of turns that finished while a sibling was still speaking,
  /// in finish order: their handoffs wait for the settle the last one causes.
  final List<String> _parked = [];

  /// How deep the round ran when each reply finished, kept for the settle
  /// that reads it — the turn entries are gone from the table by then.
  final Map<String, int> _finished = {};

  /// The dispatch running now, completed once it and every pass asked of it
  /// meanwhile have run.
  Completer<void>? _dispatching;
  bool _dispatchPending = false;

  var _said = 0;

  bool get isEmpty => _queues.values.every((q) => q.isEmpty);

  /// The user prompts no turn has opened on for every member they name, in
  /// the order they were scheduled.
  List<Message> get waiting {
    final items = <String, ScheduledItem>{
      for (final queue in _queues.values)
        for (final item in queue)
          if (!item.isHandoff) item.prompt.id: item,
    }.values.toList()..sort((a, b) => a.said.compareTo(b.said));
    return [for (final item in items) item.prompt];
  }

  /// Queue a user prompt for [members].
  void addPrompt(List<String> members, Message prompt) {
    final said = _said++;
    for (final member in members) {
      (_queues[member] ??= []).add(
        ScheduledItem(prompt, generation: 0, said: said),
      );
    }
  }

  /// Hand [members] a turn on [reply], one generation past [generation].
  /// [thread] is the conversation, for which of two handoffs is the later. A
  /// reply naming nobody is the round ending, so it queues nothing.
  ///
  /// Post: each of [members] holds exactly one waiting handoff.
  void addHandoff(
    List<String> members,
    Message reply, {
    required int generation,
    required List<Message> thread,
  }) {
    for (final member in members) {
      final queue = _queues[member] ??= [];
      final waiting = queue.indexWhere((item) => item.isHandoff);
      final deeper = waiting < 0 ? 0 : queue[waiting].generation;
      // The later of the two in the thread is the one kept: the turn's
      // history stops before its prompt, so the earlier must be inside it.
      final held = waiting < 0 ? null : queue[waiting].prompt;
      final later = held != null && thread.indexOf(held) > thread.indexOf(reply)
          ? held
          : reply;
      final next = ScheduledItem(
        later,
        generation: deeper > generation + 1 ? deeper : generation + 1,
      );
      if (waiting < 0) {
        queue.add(next);
      } else {
        queue[waiting] = next;
      }
    }
    assert(_oneHandoffEach());
  }

  /// Run what the schedule holds. Sequential order runs one item at a time —
  /// the first of the schedule, whatever member it names — and what follows
  /// dispatches at the settle it causes. Parallel order answers with one turn
  /// per member at once, each FIFO's head; relay the same, skipping a member
  /// with a turn in flight.
  ///
  /// A dispatched item is off its FIFO before [run] opens its turn, so a
  /// settle re-entering while the turn runs finds the schedule behind it and
  /// not the item running. Re-entering is real — a say landing mid-[run]
  /// reads the same queue — so a second call asks for a pass rather than
  /// running one beside it, and completes when that pass has run. Whoever
  /// awaits a dispatch has its answer: what it may run has opened, and what
  /// it may not is still queued. [run] must not itself await a dispatch,
  /// which would be waiting on the pass it is part of.
  ///
  /// [ordering] and [cap] are read at each pass, so a settings edit reaches
  /// the pass a re-entering dispatch asks for.
  ///
  /// Post: nothing past [cap] was run, and under relay nothing was run for a
  /// member [busy] named.
  Future<void> dispatch({
    required OmadaOrdering Function() ordering,
    required int Function() cap,
    required Set<String> Function() busy,
    required Future<void> Function(String member, ScheduledItem item) run,
  }) async {
    final running = _dispatching;
    if (running != null) {
      _dispatchPending = true;
      return running.future;
    }
    final done = _dispatching = Completer<void>();
    try {
      await _pass(ordering(), cap(), busy, run);
      while (_dispatchPending) {
        _dispatchPending = false;
        // Cleared meanwhile: a room let go has no settings left to read.
        if (isEmpty) break;
        await _pass(ordering(), cap(), busy, run);
      }
    } finally {
      // Cleared in the same step as the last check of the flag, so a call
      // landing after it starts a dispatch of its own rather than waiting on
      // one that will not run its pass.
      _dispatching = null;
      done.complete();
    }
  }

  Future<void> _pass(
    OmadaOrdering ordering,
    int cap,
    Set<String> Function() busy,
    Future<void> Function(String, ScheduledItem) run,
  ) async {
    var started = 0;
    for (final member in _queues.keys.toList()) {
      final items = _queues[member];
      if (items == null || items.isEmpty) {
        if (items != null) _queues.remove(member);
        continue;
      }
      // The cap stops a member's handoff wave, not the user's words: a capped
      // head is dropped and the generation zero item behind it kept.
      final item = items.first;
      if (item.isHandoff && item.generation >= cap) {
        items.removeAt(0);
        if (items.isEmpty) _queues.remove(member);
        continue;
      }
      if (!ordering.admits(
        started: started,
        memberBusy: busy().contains(member),
      )) {
        continue;
      }
      items.removeAt(0);
      if (items.isEmpty) _queues.remove(member);
      started++;
      await run(member, item);
    }
  }

  /// [replyId]'s turn has left the table at [generation]: the depth its
  /// handoff will land one past.
  void finished(String replyId, int generation) =>
      _finished[replyId] = generation;

  /// A reply that finished while a sibling still speaks waits for the wave.
  void park(String replyId) => _parked.add(replyId);

  /// The replies the settle hands off from, in the order they finished — the
  /// parked ones, then [own] — and forgets the depth of every other.
  List<String> settle(String? own) {
    final ids = [..._parked, ?own];
    _parked.clear();
    _finished.removeWhere((id, _) => !ids.contains(id));
    return ids;
  }

  /// How deep the round ran when [replyId] finished; zero where unknown.
  int generationOf(String replyId) => _finished[replyId] ?? 0;

  /// Take back the user prompt [id] from every queue it waits in: a say
  /// withdrawn before its turn ran. Whether any queue held it.
  bool dropPrompt(String id) {
    var dropped = false;
    for (final queue in _queues.values) {
      final before = queue.length;
      queue.removeWhere((item) => !item.isHandoff && item.prompt.id == id);
      dropped |= queue.length < before;
    }
    return dropped;
  }

  /// Nothing queued, nothing parked to hand off from: what was stopped or
  /// failed is over. The says that waited, which nothing answers now.
  List<Message> clear() {
    final waited = {
      for (final queue in _queues.values)
        for (final item in queue)
          if (!item.isHandoff) item.prompt.id: item.prompt,
    };
    _queues.clear();
    _parked.clear();
    _finished.clear();
    return [...waited.values];
  }

  bool _oneHandoffEach() =>
      _queues.values.every((q) => q.where((i) => i.isHandoff).length <= 1);
}
