part of "sub_agent_rooms.dart";

/// One conversation's sub-agents at work: what its room shows and what its
/// Stop reaches, and the ones it left running in the background.
class _Children implements ChatSubAgents {
  _Children(this._registry, this._parent) {
    slots = FifoLimit(
      _registry.maxInBackground,
      changed: (wait) => list(wait.id),
    );
  }

  final SubAgentRooms _registry;
  final ConversationRef _parent;

  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  /// The places its sub-agents in the background take turns for, one wait
  /// per call — one sub-agent may be asked twice while it waits: only a
  /// chat's run any there.
  late final FifoLimit<({String id, String callId})> slots;

  bool _waits(String id) => slots.waiting.any((wait) => wait.id == id);

  /// Each one asked, by id: what it was last asked, which the list shows of
  /// one at work, and its room, to stop, and whose turn in a room started it.
  final _asked =
      <String, ({RunningSubAgent info, ChatRoom room, String? owner})>{};

  Iterable<String> askedIdsOf(String? owner) => _asked.entries
      .where((entry) => entry.value.owner == owner)
      .map((entry) => entry.key);

  bool _askedBy(String id, String? owner) {
    final asked = _asked[id];
    return asked != null && asked.owner == owner;
  }

  bool isAsked(String id) => _asked.containsKey(id);

  void asked(
    _SubAgent sub, {
    required String callId,
    required String prompt,
    bool background = false,
    String? owner,
  }) {
    _asked[sub.id] = (
      info: RunningSubAgent(
        id: sub.id,
        callId: callId,
        agent: sub.agent,
        prompt: prompt,
        background: background,
      ),
      room: sub.room,
      owner: owner,
    );
  }

  /// The call [callId] went on waiting on [sub] after the turn that made it
  /// answered it as one in the background: its answer is the inbox's when it
  /// lands, and the list says so.
  void backgrounded(
    _SubAgent sub, {
    required String callId,
    required String prompt,
  }) {
    asked(sub, callId: callId, prompt: prompt, background: true);
    list(sub.id);
  }

  /// What each running call of this conversation can be stopped or moved to
  /// the background through, by the call it answers.
  final _actions = <String, TurnAction>{};

  /// [action] is the call [TurnAction.callId]'s, while it runs.
  void attached(TurnAction action) => _actions[action.callId] = action;

  /// What the user may do to the sub-agent call [callId] while it runs; null
  /// where nothing of that call is still working.
  @override
  CallControls? actionOf(String callId) {
    final action = _actions[callId];
    if (action != null) {
      if (action.canStop || action.canBackground) return action;
      _actions.remove(callId);
    }
    // One carried on after a restart, or listed without a call of this turn's
    // behind it: what there is is the chat's to stop.
    final listed = running.value.firstWhereOrNull((a) => a.callId == callId);
    return listed == null ? null : _ListedCall(this, listed);
  }

  /// Sub-agent [id], where [_parent] started it: in [conversation], or
  /// asked since, and by [owner] where the parent is a room.
  Future<_SubAgent?> reopen(
    String id,
    List<Message> conversation, {
    String? owner,
  }) async =>
      _askedBy(id, owner) || taskIds(conversation, owner: owner).contains(id)
      ? _registry._reopen(_parent.child(id))
      : null;

  /// [sub], cut off answering [asked], answering it to the end.
  Future<Answer> carryOn(_SubAgent sub, Message asked, {String? owner}) {
    this.asked(sub, callId: asked.id, prompt: asked.plainText, owner: owner);
    return sub.room.resumeAnswering(asked.id);
  }

  var _carriedOn = false;

  /// Carry on, once a launch, the work a chat had in the background when
  /// the app went — each call answered at once — its answer the report it
  /// would have been: a sub-agent cut off is resumed, and one still waiting
  /// for a place is asked again. A call [conversation] still owes an answer
  /// is the foreground's.
  @override
  Future<void> carryOnBackground(List<Message> conversation) async {
    if (!_parent.isChat || _carriedOn || _registry._leaving) return;
    _carriedOn = true;
    final results = {
      for (final message in conversation)
        for (final part in message.parts.whereType<ToolResultPart>())
          part.result.callId: part.result,
    };
    // Only a call answered as one in the background left work to carry on: a
    // foreground call was waited on, and an Omada member's is foreground.
    final tasks = [
      for (final message in conversation)
        for (final part in message.parts.whereType<ToolCallPart>())
          if (part.toolCall.name == taskToolName &&
              results[part.toolCall.id]?.backgrounded == true)
            part.toolCall,
    ];
    for (final task in tasks) {
      final sub = await reopen(task.id, conversation);
      if (sub?.cutOff case final asked? when results.containsKey(asked.id)) {
        this.asked(
          sub!,
          callId: asked.id,
          prompt: asked.plainText,
          background: true,
        );
        inBackground(
          sub,
          asked.id,
          asked.plainText,
          () => sub.room.resumeAnswering(asked.id),
        );
      } else if (sub == null || !sub.wasAsked(task.id)) {
        await _askAgain(task, sub);
      }
    }
  }

  /// [task], a call answered as one in the background whose sub-agent never
  /// began it, still waiting for a place when the app went, asked again. A
  /// wait stopped is written down as it ends, so only one the app's going
  /// cut off is here.
  Future<void> _askAgain(ToolCall task, _SubAgent? opened) async {
    final args = decodeArgs(task.argumentsJson);
    if (args case {
      "agent": final String agent,
      "prompt": final String prompt,
    }) {
      await _startAgain(task.id, agent, prompt, opened);
    }
  }

  Future<void> _startAgain(
    String id,
    String agent,
    String prompt,
    _SubAgent? opened,
  ) async {
    try {
      final project = (await _registry._repo.loadState(
        _parent.chatId,
      ))?.project;
      final sub =
          opened ??
          await _registry._open(
            _parent.child(id),
            agent: _registry._agentName(agent, project),
          );
      asked(sub, callId: id, prompt: prompt, background: true);
      inBackground(sub, id, prompt, () => sub.ask(id, prompt));
    } catch (e) {
      logFailure("subagents", "could not ask $id again", e);
    }
  }

  /// [answer], to [prompt] asked as [callId], run in one of the chat's
  /// background places and reported to [_parent] once it lands. One whose
  /// wait was taken away reports that it was stopped, and its transcript
  /// says so, so a later launch does not carry it on.
  void inBackground(
    _SubAgent sub,
    String callId,
    String prompt,
    Future<Answer> Function() answer,
  ) => unawaited(
    slots
        // Not begun where its chat went while it waited.
        .hold(
          (id: sub.id, callId: callId),
          () => sub.inTurn(
            callId,
            () => _registry._closedTo(_parent)
                ? Future.value(const Answer.none())
                : answer(),
          ),
        )
        .catchError((Object _) async {
          // The app's going drops every wait too: that one carries on later.
          if (!_registry._leaving) {
            await sub.stoppedBefore(callId, prompt);
          }
          return const Answer.none();
        }, test: (e) => e is WaitDropped)
        .then((answer) => report(sub, callId, answer))
        .catchError((Object e) {
          logFailure("subagents", "no report from ${sub.id}", e);
        }),
  );

  /// [answer], to the call [callId] that nobody waited on, posted to
  /// [_parent]'s inbox.
  void report(_SubAgent sub, String callId, Answer answer) {
    final result = answer.resultFor(sub.who);
    _registry.report(
      _parent,
      SubAgentReport(
        agentId: sub.id,
        agent: sub.agent,
        callId: callId,
        output: [
          result.output,
          ?result.exceptionInfo,
        ].where((s) => s.trim().isNotEmpty).join("\n"),
        failed: result.returnCode != 0,
        // Whoever stopped it knows: its parent's stop, the user's pill, or the
        // chat's going. The parent reads a user's stop at its next step.
        stopped: answer.end == TurnEnd.aborted,
      ),
    );
  }

  /// What sub-agent [id] is answering now, where it is at work, and owned by
  /// [owner] where the parent is a room.
  RunningSubAgent? at(String id, {String? owner}) => _askedBy(id, owner)
      ? running.value.firstWhereOrNull((r) => r.id == id)
      : null;

  /// Sub-agent [id]'s room started or stopped working, or its wait for a
  /// place began or ended: listed while either holds, being work it was
  /// asked to do.
  void list(String id) {
    final rest = [
      for (final r in running.value)
        if (r.id != id) r,
    ];
    final asked = _asked[id];
    final listed = asked != null && (asked.room.state.isRunning || _waits(id));
    running.value = listed ? [...rest, asked.info] : rest;
    // A call nothing can be done to any more leaves no handle behind.
    if (!listed) _actions.remove(asked?.info.callId);
  }

  /// Only a chat's holds any: every sub-agent in the chat, at any depth,
  /// asks through the chat's banner.
  @override
  final ValueNotifier<List<ToolApproval>> approvals = ValueNotifier(const []);

  /// What each sub-agent asks, by its room.
  final _asking = <ChatRoom, List<ToolApproval>>{};

  void asking(_SubAgent sub, List<ToolApproval> asked) {
    if (asked.isEmpty) {
      _asking.remove(sub.room);
    } else {
      _asking[sub.room] = asked;
    }
    final all = [for (final list in _asking.values) ...list];
    if (!const ListEquality<ToolApproval>().equals(all, approvals.value)) {
      approvals.value = all;
    }
  }

  @override
  Future<bool> respondApproval(
    String id,
    ApprovalResponse response, {
    ToolApproval? approval,
  }) async {
    final room = _asking.entries
        .firstWhereOrNull((e) => e.value.any((a) => a.id == id))
        ?.key;
    if (room == null) return false;
    await room.respondApproval(id, response, approval: approval);
    return true;
  }

  /// Its chat is gone: no wait is given a place, and nothing is listed.
  void close() {
    slots.close();
    _actions.clear();
    running.value = const [];
  }

  /// Whether a stop under way interrupts the ones its turn waits on.
  bool get interrupts => _interrupts;
  bool _interrupts = false;

  @override
  Future<void> interrupting(Future<void> Function() stop) async {
    _interrupts = true;
    try {
      await stop();
    } finally {
      _interrupts = false;
    }
  }

  @override
  Future<void> stop(String id) async {
    if (slots.dropWhere((wait) => wait.id == id)) return;
    final room = _asked[id]?.room;
    if (room == null || !room.state.isRunning) return;
    await room.abort();
  }
}

/// A sub-agent listed at work whose call is the chat's to stop: one carried
/// on after a restart, or one started in the background.
final class _ListedCall implements CallControls {
  _ListedCall(this._children, this.listed);

  final _Children _children;
  final RunningSubAgent listed;

  /// The user's stop reaches any sub-agent listed in the room, whichever
  /// member's turn started it.
  @override
  bool get canStop => _children.isAsked(listed.id);

  @override
  bool get canBackground => false;

  @override
  Future<void> stop() => _children.stop(listed.id);

  @override
  Future<bool> background() async => false;
}
