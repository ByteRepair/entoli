part of "sub_agent_rooms.dart";

/// A sub-agent: its room, and the agent it runs as.
class _SubAgent {
  _SubAgent(this.ref, this.room, this.agent, this._repo);

  final ConversationRef ref;
  final ChatRoom room;
  final String agent;
  final ChatRepository _repo;

  String get id => ref.agentId!;

  /// How a result or a report names it.
  String get who => _named(id, agent);

  Future<void> _inTurn = Future.value();

  /// [answer], once what it was asked in the background before has been
  /// answered: two given places at once would otherwise be one turn, the
  /// second steered into the first. A stop for [callId] ends the wait, and
  /// it is never asked.
  Future<Answer> inTurn(String callId, Future<Answer> Function() answer) {
    final before = _inTurn;
    Future<Answer> afterIt() async =>
        await _reached(before, callId) ? await answer() : const Answer.none();
    final mine = afterIt();
    // Whoever is next waits for what was before this one too, which a stop
    // leaves running.
    _inTurn = before.then((_) => mine).then((_) {}, onError: (Object _) {});
    return mine;
  }

  /// Wait for [ready]; false where a stop for [callId] came first.
  Future<bool> _reached(Future<void> ready, String callId) async {
    var isReady = false;
    final waited = ready.then((_) => isReady = true);
    while (!isReady && !room.heldStops.holds(callId)) {
      await Future.any([waited, room.heldStops.next]);
    }
    return !room.heldStops.holds(callId);
  }

  Future<_SubAgent> get ready => room.loaded.then((_) => this);

  /// The compaction its last turn left running, which its next waits for: a
  /// turn started under it would send the session it is about to replace.
  Future<void>? _compacting;

  /// Compacted between its turns, as a chat is, so one carried on with many
  /// follow-ups stays within its model's window.
  void compactIfFull() {
    final mine = _compacting = room.compactIfFull().catchError((Object e) {
      logFailure("compact", "auto-compact failed for $id", e);
    });
    mine.whenComplete(() {
      if (identical(_compacting, mine)) _compacting = null;
    });
  }

  /// Whether its last message is its answer to the call [callId], cut off
  /// by the app's going: a call queued behind another never began its own.
  bool cutOffAnswering(String callId) {
    final chat = room.state.chat;
    if (chat == null || !chat.unfinished || room.state.isRunning) return false;
    final reply = replyTo(chat.messages, callId);
    return reply != null && chat.messages.last == reply;
  }

  /// Its answer to [callId], where the turn writing it closed.
  Future<Answer?> answered(String callId) async {
    if (room.state.isRunning) return null;
    final reply = replyTo(room.state.chat?.messages ?? const [], callId);
    if (reply == null) return null;
    final end = (await _repo.subAgentRecords(ref.chatId, ref.agentId!))
        .whereType<TurnEndRecord>()
        .lastWhereOrNull((record) => record.messageId == reply.id);
    return end == null ? null : Answer(reply, end.reason);
  }

  /// The call [callId] was stopped before it began answering [prompt].
  Future<void> stoppedBefore(String callId, String prompt) =>
      room.withdraw(_say(callId, prompt));

  /// Whether it was ever asked the call [callId].
  bool wasAsked(String callId) =>
      room.state.chat?.messages.any((m) => m.id == callId) ?? false;

  /// The call whose answer the app's going cut off, where there is one.
  Message? get cutOff {
    final messages = room.state.chat?.messages ?? const <Message>[];
    if (messages.length < 2) return null;
    final asked = messages[messages.length - 2];
    return cutOffAnswering(asked.id) ? asked : null;
  }

  /// Say [text] to it as the call [callId], and its answer once the turn
  /// writing it is over.
  Future<Answer> ask(String callId, String text) async {
    if (!await _reached(_compacting ?? Future.value(), callId)) {
      return const Answer.none();
    }
    return room.ask(_say(callId, text));
  }

  Message _say(String callId, String text) => Message(
    id: callId,
    role: MessageRole.user,
    createdAt: DateTime.now(),
    parts: [MessagePart.text(text: text)],
    addressees: ["@$agent"],
  );
}

/// How a result or a report names a sub-agent.
String _named(String id, String agent) => "Sub-agent $id (@$agent)";
