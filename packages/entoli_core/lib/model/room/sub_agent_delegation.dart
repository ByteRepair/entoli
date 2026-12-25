part of "sub_agent_rooms.dart";

/// What one turn of [_ref] hands work to: its sub-agents, over the
/// registry's rooms, its sub-sessions where it starts any, and its parent
/// where it has one.
class _TurnDelegation implements Delegation {
  _TurnDelegation(
    this._registry,
    this._ref, {
    required this.project,
    required this.conversation,
    required this.compactions,
    this.owner,
    this.omada = false,
    this.parent,
    this.sessions,
  });

  final SubAgentRooms _registry;
  final ConversationRef _ref;
  final String? project;
  final List<Message> conversation;
  final List<ConversationCompaction> compactions;

  /// Who answers a chat's turn, which owns the sub-agents its `task` starts;
  /// null on a sub-agent's own turn, whose conversation is already its own.
  final String? owner;

  /// Whether the project runs as an Omada room: its members' sub-agents are
  /// foreground, member-scoped work, not sub-sessions or background reports.
  final bool omada;

  final _Parent? parent;
  final SubSessions? sessions;

  /// The sub-agents this turn waits on, which its stop stops. One in the
  /// background is the conversation's, not the turn's, and runs on.
  final _waitedOn = <_Wait>{};

  /// Set as this turn is stopped: a sub-agent it would ask after that is
  /// never asked.
  bool _stopped = false;

  _Children get _children => _registry._childrenOf(_ref);

  /// Only a chat's sub-agents run in the background: a sub-agent's report
  /// would reach nobody once the sub-agent had finished. An Omada room has
  /// none, its members sharing the chat's inbox.
  bool get _runsInBackground => _ref.isChat && !omada;

  /// How a stop under way ends a sub-agent: the app going away leaves it to
  /// be carried on, the user's stop does not.
  Stop get _how =>
      _registry._leaving || _children.interrupts ? Stop.interrupt : Stop.abort;

  @override
  bool get startsSessions => sessions != null;

  @override
  bool get hasParent => parent != null;

  @override
  Future<TurnAction> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) async {
    final sub = await _registry._open(
      _ref.child(id),
      agent: _registry._agentName(agent, project),
      forked: fork ? forkRecords(forkOf(conversation), compactions) : const [],
    );
    return _ask(sub, callId: id, text: prompt, background: background);
  }

  @override
  Future<TurnAction> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) async {
    if (to == parentAddress && parent != null) {
      return SettledAction(callId, await parent!.tell(text));
    }
    if (await _reopenChild(to) case final sub?) {
      if (_children.at(to, owner: owner) case final working?
          when sub.room.state.isRunning) {
        return SettledAction(
          callId,
          _steer(sub, working, callId: callId, text: text),
        );
      }
      return _ask(sub, callId: callId, text: text, background: background);
    }
    final sessions = this.sessions;
    if (sessions != null && await sessions.has(to)) {
      await sessions.message(to, text);
      return SettledAction(
        callId,
        ShellResult(
          returnCode: 0,
          output:
              "Sent to sub-session $to. How its turn ends reaches you as a "
              "report.",
        ),
      );
    }
    return SettledAction(callId, ShellResult.failed(await _unknown(to)));
  }

  /// [text] to [sub], at work answering [working]: read at its next step,
  /// and answered in what it answers that call with. A message that missed
  /// that turn opens one of its own, whose answer is a report.
  ShellResult _steer(
    _SubAgent sub,
    RunningSubAgent working, {
    required String callId,
    required String text,
  }) {
    unawaited(
      sub
          .ask(callId, text)
          .then((answer) {
            final steered = replyTo(
              sub.room.state.chat?.messages ?? const [],
              working.callId,
            );
            if (answer.reply?.id == steered?.id) return;
            _children.report(sub, callId, answer);
          })
          .catchError((Object e) {
            logFailure("subagents", "no answer to a steer of ${sub.id}", e);
          }),
    );
    return ShellResult(
      returnCode: 0,
      output:
          "${sub.who} is working: it reads this at its next step, and what "
          "it answers ${working.callId} with says what came of it.",
    );
  }

  @override
  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  }) => sessions!.start(
    title: title,
    prompt: prompt,
    fork: fork ? (conversation: conversation, compactions: compactions) : null,
  );

  @override
  Future<ShellResult> stop(String id) async {
    if (_started.contains(id)) {
      if (_children.at(id, owner: owner) == null) {
        return ShellResult(returnCode: 0, output: "Sub-agent $id is idle.");
      }
      await _children.stop(id);
      return ShellResult(returnCode: 0, output: "Stopped sub-agent $id.");
    }
    final sessions = this.sessions;
    if (sessions != null && await sessions.has(id)) {
      return ShellResult(
        returnCode: 0,
        output: await sessions.stop(id)
            ? "Stopped sub-session $id."
            : "Sub-session $id is idle.",
      );
    }
    return ShellResult.failed(await _unknown(id));
  }

  @override
  Future<ShellResult?> resume(String id, {required String callId}) async {
    final sub = await _reopenChild(id);
    if (sub == null) return null;
    if (sub.cutOff case final asked? when asked.id == callId) {
      return _waitFor(
        sub,
        callId,
        () => _children.carryOn(sub, asked, owner: owner),
      );
    }
    // Finished as the turn waiting on it was cut off.
    return (await sub.answered(callId))?.resultFor(sub.who);
  }

  /// [sub] asked what [text] says as [callId]: the one start path, whether
  /// the call waits on the answer or leaves it in the background. What
  /// answers the call is the action's result.
  TurnAction _ask(
    _SubAgent sub, {
    required String callId,
    required String text,
    required bool background,
  }) {
    if (_stopped) return SettledAction(callId, _notAsked(sub));
    final inBackground = background && _runsInBackground;
    _children.asked(
      sub,
      callId: callId,
      prompt: text,
      background: inBackground,
      owner: owner,
    );
    final action = _SubAgentAction(
      this,
      sub,
      callId: callId,
      text: text,
      inBackground: inBackground,
    );
    _children.attached(action);
    inBackground ? action._startInBackground() : action._wait();
    return action;
  }

  /// [answer] as the result of a call that waits on [sub], whom this turn's
  /// stop stops meanwhile.
  Future<ShellResult> _waitFor(
    _SubAgent sub,
    String callId,
    Future<Answer> Function() answer,
  ) async {
    if (_stopped) return _notAsked(sub);
    final wait = _Wait(sub, callId);
    _waitedOn.add(wait);
    try {
      return (await answer()).resultFor(sub.who);
    } finally {
      _waitedOn.remove(wait);
      wait.over();
    }
  }

  ShellResult _notAsked(_SubAgent sub) =>
      ShellResult.failed("${sub.who} was not asked: the turn stopped.");

  /// The ids of the sub-agents this conversation started: transcripts are
  /// kept by id alone, whoever started them, so one is this conversation's
  /// only where it started it — this run, or in a `task` it holds. In a team
  /// room a member owns only the `task`s its own replies made.
  Set<String> get _started => {
    ..._children.askedIdsOf(owner),
    ...taskIds(conversation, owner: owner),
  };

  Future<_SubAgent?> _reopenChild(String id) =>
      _children.reopen(id, conversation, owner: owner);

  Future<String> _unknown(String id) async {
    final known = [..._started, ...?await sessions?.ids()];
    return "No sub-agent${sessions == null ? "" : " or sub-session"} is "
        "called $id."
        "${known.isEmpty ? "" : " This conversation's are: "
                  "${known.join(", ")}."}";
  }

  /// Interrupted rather than stopped where the app is going away, so
  /// carrying this turn on carries them on.
  @override
  Future<void> cancel() async {
    _stopped = true;
    final waited = [..._waitedOn];
    _waitedOn.clear();
    await Future.wait(waited.map((wait) => wait.stop(_how)));
  }
}

/// A call waiting on [sub]: foreground it answers with what the sub-agent
/// answers, background it answers at once and the report reaches the inbox
/// when the answer lands. Either way it is one start, so moving the call
/// between them asks the sub-agent once.
final class _SubAgentAction implements TurnAction {
  _SubAgentAction(
    this._delegation,
    this._sub, {
    required this.callId,
    required this.text,
    required this.inBackground,
  });

  final _TurnDelegation _delegation;
  final _SubAgent _sub;

  @override
  final String callId;

  /// What it was asked.
  final String text;

  /// Whether the call has been answered as one in the background — started
  /// there, or moved there since: its answer is the inbox's when it lands.
  bool inBackground;

  final _answer = Completer<ShellResult>();
  _Wait? _held;

  @override
  bool get canStop => _delegation._children.at(_sub.id) != null;

  @override
  bool get canBackground =>
      _delegation._runsInBackground && !inBackground && !_answer.isCompleted;

  @override
  Future<ShellResult> get result => _answer.future;

  /// What the call answers with once it is moved to the background.
  ShellResult get backgroundAnswer => ShellResult(
    returnCode: 0,
    output: startedInBackground(_sub.id, _sub.agent),
    backgrounded: true,
  );

  @override
  ValueListenable<String?>? get output => null;

  /// The foreground's: the turn waits on it, and its stop stops the
  /// sub-agent's turn for the call.
  void _wait() {
    final wait = _Wait(_sub, callId);
    _held = wait;
    _delegation._waitedOn.add(wait);
    _sub
        .inTurn(callId, () => _sub.ask(callId, text))
        .then(
          (answer) {
            _settled(wait);
            try {
              if (_answer.isCompleted) {
                // Moved to the background while it ran: the inbox hears how
                // it ended.
                _delegation._children.report(_sub, callId, answer);
              } else {
                _answer.complete(answer.resultFor(_sub.who));
              }
            } catch (e) {
              logFailure("subagents", "no answer for ${_sub.id}", e);
              if (!_answer.isCompleted) {
                _answer.complete(ShellResult.failed("$e"));
              }
            }
          },
          onError: (Object e) {
            _settled(wait);
            if (!_answer.isCompleted) {
              _answer.complete(ShellResult.failed("$e"));
            }
          },
        );
  }

  void _settled(_Wait wait) {
    _delegation._waitedOn.remove(wait);
    if (_held == wait) _held = null;
    wait.over();
  }

  /// The background's: the report goes to the inbox, and the call is
  /// answered at once.
  void _startInBackground() {
    _delegation._children.inBackground(
      _sub,
      callId,
      text,
      () => _sub.ask(callId, text),
    );
    if (!_answer.isCompleted) _answer.complete(backgroundAnswer);
  }

  @override
  Future<bool> background() async {
    if (!canBackground) return false;
    inBackground = true;
    _delegation._children.backgrounded(_sub, callId: callId, prompt: text);
    // The turn's stop no longer reaches it: it is the chat's sub-agent now,
    // and what it answers is the inbox's.
    final wait = _held;
    if (wait != null) _settled(wait);
    if (!_answer.isCompleted) _answer.complete(backgroundAnswer);
    return true;
  }

  @override
  Future<void> stop() async {
    // Answered as the background's: the sub-agent is the chat's to stop.
    if (inBackground) {
      if (canStop) await _delegation._children.stop(_sub.id);
      return;
    }
    final wait = _held;
    if (wait != null) await wait.stop(_delegation._how);
  }
}

/// What sub-agent [id] answers to a call it got in the background: the
/// call's own result, said at once.
String startedInBackground(String id, String agent) =>
    "${_named(id, agent)} is working in the background. Its report "
    "reaches you when it finishes; `$sendMessageToolName` to $id tells it "
    "more.";

/// The ids of the `task` calls in [conversation]: the sub-agents it started.
/// With [owner], only those in a reply [owner] wrote, an Omada member's own
/// sub-agents.
Set<String> taskIds(List<Message> conversation, {String? owner}) => {
  for (final message in conversation)
    if (owner == null || nameOf(message.author) == owner)
      for (final part in message.parts.whereType<ToolCallPart>())
        if (part.toolCall.name == taskToolName) part.toolCall.id,
};

/// A call waiting on [sub]'s answer, which the turn that made it stops.
final class _Wait {
  _Wait(this.sub, this.callId);

  final _SubAgent sub;
  final String callId;
  final _over = Completer<void>();

  /// Stop [sub]'s turn for this call, and return once the wait is over: a
  /// turn not begun yet is stopped as it begins, or the call never asked.
  Future<void> stop(Stop how) async {
    await sub.room.stopAnswering(callId, how);
    await _over.future;
  }

  void over() {
    sub.room.heldStops.drop(callId);
    if (!_over.isCompleted) _over.complete();
  }
}
