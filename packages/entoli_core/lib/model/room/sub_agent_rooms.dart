import "dart:async";

import "package:flutter/foundation.dart" show ValueNotifier;

import "package:collection/collection.dart";

import "../agent_backend.dart" show sendMessageToolName, taskToolName;
import "../answer.dart";
import "../background_report.dart";
import "../chat_log.dart" show ChatRecord, TurnEnd, replay;
import "../chat_repository.dart";
import "../conversation_ref.dart";
import "../delegation.dart";
import "../log.dart";
import "../models.dart";
import "../omada_ordering.dart";
import "../prompt_library.dart" show nameOf;
import "../shell.dart" show ShellResult;
import "../sub_agent_log.dart" show replyTo;
import "../sub_agents.dart";
import "../sub_sessions.dart";
import "chat_room.dart";
import "room_state.dart";
import "roster.dart";

/// Every sub-agent's room, by its conversation: built the first time one is
/// started or spoken to, and kept while its chat is, so one in the background
/// outlives the turn that started it and a message to it later finds what it
/// said. A sub-agent's room is a [ChatRoom] like a chat's, its host this
/// registry rather than a page. See "Sub-agents" in
/// `packages/entoli_core/lib/agent/AGENTS.md`.
class SubAgentRooms {
  SubAgentRooms(this._repo, {required this.openChat, this.maxInBackground = 8});

  final ChatRepository _repo;

  /// How many of a chat's sub-agents run in the background at once; the rest
  /// wait their turn. A batch's cap bounds the ones it waits on, and a call
  /// in the background returns at once, so that cap never reached these.
  final int maxInBackground;

  /// Opens a chat's room where none is, so a report posted while nobody had
  /// the chat open still wakes its agent.
  final void Function(String chatId) openChat;

  final _rooms = <ConversationRef, _SubAgent>{};
  final _children = <ConversationRef, _Children>{};

  /// The chats deleted, which nothing reports to again.
  final _gone = <String>{};

  /// The app is going away: a sub-agent is interrupted rather than stopped,
  /// and nobody is left to hear a report.
  bool _leaving = false;

  /// Chat [chatId]'s own sub-agents at work.
  ChatSubAgents of(String chatId) => _childrenOf(ConversationRef.chat(chatId));

  _Children _childrenOf(ConversationRef parent) =>
      _children.putIfAbsent(parent, () => _Children(maxInBackground));

  /// What [ref]'s turn hands work to. [conversation] is that turn's, up to
  /// and including what it was asked, for a fork to copy; [parentChat] is
  /// the chat that started [ref]'s chat as a sub-session. Sub-sessions go
  /// one level down: only a chat no other started is given [sessions].
  ///
  /// A chat's first turn since launch carries on the sub-agents it left
  /// working in the background when the app went.
  Delegation delegationFor(
    ConversationRef ref, {
    required String? project,
    required List<Message> conversation,
    List<ConversationCompaction> compactions = const [],
    String? parentChat,
    SubSessions? sessions,
  }) {
    final delegation = _TurnDelegation(
      this,
      ref,
      project: project,
      conversation: conversation,
      compactions: compactions,
      parent: switch (ref.parent) {
        _? => _ParentAgent(this, ref),
        null when parentChat != null => _ParentSession(this, ref, parentChat),
        null => null,
      },
      sessions: ref.isChat && parentChat == null ? sessions : null,
    );
    if (ref.isChat && _carriedOn.add(ref.chatId)) {
      unawaited(delegation._carryOnBackground());
    }
    return delegation;
  }

  /// The chats whose background sub-agents were carried on since launch.
  final _carriedOn = <String>{};

  /// Sub-agent [ref], running as `@`[agent], its room loaded; its
  /// transcript is begun with [forked] where there is none yet.
  Future<_SubAgent> _open(
    ConversationRef ref, {
    required String agent,
    List<ChatRecord> forked = const [],
  }) async {
    if (_rooms[ref] case final open?) return open.ready;
    if (forked.isNotEmpty &&
        (await _repo.subAgentRecords(ref.chatId, ref.agentId!)).isEmpty) {
      await _repo.appendTo(ref, forked);
    }
    // A second open of the same id while the first awaited.
    final open = _rooms[ref] ??= _SubAgent(
      ref,
      ChatRoom(ref, _repo, _SubAgentHost(this, ref, agent)),
      agent,
    );
    return open.ready;
  }

  /// Sub-agent [ref] where it has a transcript to open, as whoever wrote its
  /// replies; null where it never ran.
  Future<_SubAgent?> _reopen(ConversationRef ref) async {
    if (_rooms[ref] case final open?) return open.ready;
    final transcript = replay(
      await _repo.subAgentRecords(ref.chatId, ref.agentId!),
    );
    if (transcript.isEmpty) return null;
    return _open(ref, agent: _authorOf(transcript));
  }

  /// Who wrote [transcript]'s replies, sigil off.
  static String _authorOf(List<Message> transcript) =>
      nameOf(
        transcript
            .lastWhere(
              (m) => m.role == MessageRole.assistant && m.author != null,
              orElse: () => transcript.last,
            )
            .author,
      ) ??
      _general;

  /// The name [agent] runs under: one the project's library holds, else
  /// `general`.
  String _agentName(String agent, String? project) =>
      _repo.libraryOf(project).find(CompletionKind.agent, agent) == null
      ? _general
      : agent;

  static const _general = "general";

  /// Sub-agent [ref]'s room changed: its parent's list follows, and the
  /// chat's banner shows what it asks.
  void _changed(ConversationRef ref, ChatViewState state) {
    final id = ref.agentId!;
    _childrenOf(ref.parent!).list(id);
    final sub = _rooms[ref];
    if (sub == null) return;
    _childrenOf(ConversationRef.chat(ref.chatId)).asking(sub, [
      for (final list in state.approvals.values)
        for (final approval in list)
          approval.copyWith(asker: "@${sub.agent} $id"),
    ]);
  }

  /// Post [report] to [to]'s inbox, and see that someone hears it: a chat it
  /// wakes is opened, a sub-agent reads it at its next step.
  void _report(ConversationRef to, BackgroundReport report) {
    if (_leaving || _gone.contains(to.chatId)) return;
    // Opened first, so the room is listening as the report lands.
    if (to.isChat && report.notification != null) openChat(to.chatId);
    _repo.inboxOf(to).post(report);
  }

  /// Interrupt every sub-agent, the app going away: [parents] interrupts the
  /// chats first, so a sub-agent's call is left open for Continue to carry
  /// on rather than answered as it is cut off, and then the ones in the
  /// background go too.
  Future<void> leave(Future<void> Function() parents) async {
    _leaving = true;
    for (final children in _children.values) {
      children.slots.close();
    }
    await parents();
    await Future.wait(_rooms.values.map((sub) => sub.room.interrupt()));
  }

  /// Let go of every room in [chatId]: the chat is gone.
  Future<void> closeChat(String chatId) async {
    _gone.add(chatId);
    final refs = [
      for (final ref in _rooms.keys)
        if (ref.chatId == chatId) ref,
    ];
    for (final ref in refs) {
      final room = _rooms.remove(ref)!.room;
      await room.abort();
      room.dispose();
    }
    _children.removeWhere((ref, children) {
      if (ref.chatId != chatId) return false;
      children.slots.close();
      return true;
    });
  }
}

/// A fixed number of places, handed out in the order they were asked for.
class _Slots {
  _Slots(this._size, {required this.changed});

  final int _size;
  var _taken = 0;

  /// [key] began or ended a wait.
  final void Function(String key) changed;

  /// Who waits for a place, by key, in the order they asked.
  final _waiting = <String, Completer<void>>{};

  bool isWaiting(String key) => _waiting.containsKey(key);

  /// [run], once a place is free; the place is given back when it is done.
  /// Throws [SlotDropped] where [drop] or [close] took the wait away.
  Future<T> hold<T>(String key, Future<T> Function() run) async {
    if (_taken < _size) {
      _taken++;
    } else {
      final turn = _waiting[key] = Completer<void>();
      changed(key);
      await turn.future;
    }
    try {
      return await run();
    } finally {
      if (_waiting.isEmpty) {
        _taken--;
      } else {
        final next = _waiting.keys.first;
        _waiting.remove(next)!.complete();
        changed(next);
      }
    }
  }

  /// [key]'s wait ends without its run; false where it was not waiting.
  bool drop(String key) {
    final turn = _waiting.remove(key);
    if (turn == null) return false;
    turn.completeError(const SlotDropped());
    changed(key);
    return true;
  }

  /// Every wait ends without its run.
  void close() {
    for (final key in [..._waiting.keys]) {
      drop(key);
    }
  }
}

/// A wait for a place, taken away before it began.
class SlotDropped implements Exception {
  const SlotDropped();
}

/// A sub-agent: its room, and the agent it runs as.
class _SubAgent {
  _SubAgent(this.ref, this.room, this.agent);

  final ConversationRef ref;
  final ChatRoom room;
  final String agent;

  String get id => ref.agentId!;

  /// How a result or a report names it.
  String get who => "Sub-agent $id (@$agent)";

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

  /// Say [text] to it as the call [callId], and its answer once the turn
  /// writing it is over.
  Future<Answer> ask(String callId, String text) async {
    await _compacting;
    return room.ask(
      Message(
        id: callId,
        role: MessageRole.user,
        createdAt: DateTime.now(),
        parts: [MessagePart.text(text: text)],
        addressees: ["@$agent"],
      ),
    );
  }
}

/// One conversation's sub-agents at work: what its room shows and what its
/// Stop reaches.
class _Children implements ChatSubAgents {
  _Children(int maxInBackground) {
    slots = _Slots(maxInBackground, changed: list);
  }

  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  /// The places its sub-agents in the background take turns for: only a
  /// chat's run any there.
  late final _Slots slots;

  /// What each was last asked, by id: what the list shows of one at work.
  final _asked = <String, RunningSubAgent>{};

  /// The rooms, to stop: set by the registry as each opens.
  final _rooms = <String, ChatRoom>{};

  /// [sub] was asked [prompt] as the call [callId].
  void asked(
    _SubAgent sub, {
    required String callId,
    required String prompt,
    bool background = false,
  }) {
    _asked[sub.id] = RunningSubAgent(
      id: sub.id,
      callId: callId,
      agent: sub.agent,
      prompt: prompt,
      background: background,
    );
    _rooms[sub.id] = sub.room;
  }

  /// What sub-agent [id] is answering now, where it is at work.
  RunningSubAgent? at(String id) =>
      running.value.firstWhereOrNull((r) => r.id == id);

  /// Sub-agent [id]'s room started or stopped working, or its wait for a
  /// place began or ended: listed while either holds, being work it was
  /// asked to do.
  void list(String id) {
    final rest = [
      for (final r in running.value)
        if (r.id != id) r,
    ];
    final info = _asked[id];
    final listed =
        info != null &&
        ((_rooms[id]?.state.isRunning ?? false) || slots.isWaiting(id));
    running.value = listed ? [...rest, info] : rest;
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

  @override
  Future<void> stop(String id) async {
    if (slots.drop(id)) return;
    final room = _rooms[id];
    if (room == null || !room.state.isRunning) return;
    await room.abort();
  }
}

/// A sub-agent's room's host: nobody watches it, it answers as its agent
/// alone, and what it does reaches its parent through the registry.
class _SubAgentHost implements RoomHost {
  _SubAgentHost(this._rooms, this._ref, this._agent);

  final SubAgentRooms _rooms;
  final ConversationRef _ref;
  final String _agent;

  @override
  Roster roster(String? project) => Roster(
    omada: false,
    library: _rooms._repo.libraryOf(project),
    lead: _agent,
  );

  @override
  OmadaOrdering ordering(String? project) => defaultOmadaOrdering;

  @override
  int maxGenerations(String? project) => 0;

  /// None: a sub-agent's requests keep the backend's own patience, and a
  /// failed one is a result its parent can redo.
  @override
  int get turnRetries => 0;

  @override
  void stateChanged(ChatViewState state) => _rooms._changed(_ref, state);

  @override
  void firstSaid(String text) {}

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) async {}

  @override
  void settledDone() => _rooms._rooms[_ref]?.compactIfFull();

  @override
  ChatSubAgents get subAgents => _rooms._childrenOf(_ref);
}

/// Whoever started a conversation, as the conversation reaches them with
/// `send_message` to [parentAddress].
sealed class _Parent {
  const _Parent(this._rooms);

  final SubAgentRooms _rooms;

  /// Tell the parent [text].
  Future<ShellResult> tell(String text);

  /// Post [text] to [parent] as said by [from], answered by [id].
  ShellResult _post(
    ConversationRef parent, {
    required String from,
    required String id,
    required String text,
    required String heard,
  }) {
    _rooms._report(parent, ParentMessage(from: from, id: id, text: text));
    return ShellResult(returnCode: 0, output: "Sent. $heard");
  }
}

/// A sub-agent's parent: the conversation whose `task` started it, which
/// waits on it unless it runs in the background.
final class _ParentAgent extends _Parent {
  const _ParentAgent(super._rooms, this._ref);

  final ConversationRef _ref;

  @override
  Future<ShellResult> tell(String text) async {
    final id = _ref.agentId!;
    final agent = _rooms._rooms[_ref]?.agent ?? SubAgentRooms._general;
    return _post(
      _ref.parent!,
      from: "Sub-agent $id (@$agent)",
      id: id,
      text: text,
      heard:
          "It hears it at its next step: where it waits on you, that is once "
          "you finish.",
    );
  }
}

/// A sub-session's parent: the chat that started it, which runs on.
final class _ParentSession extends _Parent {
  const _ParentSession(super._rooms, this._ref, this._chatId);

  final ConversationRef _ref;
  final String _chatId;

  @override
  Future<ShellResult> tell(String text) async {
    final id = _ref.chatId;
    final title = (await _rooms._repo.loadState(id))?.title ?? "";
    return _post(
      ConversationRef.chat(_chatId),
      from: 'Sub-session $id ("$title")',
      id: id,
      text: text,
      heard: "It hears it at its next step, or now where it is idle.",
    );
  }
}

/// What one turn of [_ref] hands work to: its sub-agents, over the
/// registry's rooms, its sub-sessions where it starts any, and its parent
/// where it has one.
class _TurnDelegation implements Delegation {
  _TurnDelegation(
    this._rooms,
    this._ref, {
    required this.project,
    required this.conversation,
    required this.compactions,
    this.parent,
    this.sessions,
  });

  final SubAgentRooms _rooms;
  final ConversationRef _ref;
  final String? project;
  final List<Message> conversation;
  final List<ConversationCompaction> compactions;
  final _Parent? parent;
  final SubSessions? sessions;

  /// The sub-agents this turn waits on, which its stop stops. One in the
  /// background is the conversation's, not the turn's, and runs on.
  final _waitedOn = <ChatRoom>{};

  _Children get _children => _rooms._childrenOf(_ref);

  /// Only a chat's sub-agents run in the background: a sub-agent's report
  /// would reach nobody once the sub-agent had finished.
  bool get _runsInBackground => _ref.isChat;

  @override
  bool get startsSessions => sessions != null;

  @override
  bool get hasParent => parent != null;

  @override
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) async {
    final sub = await _rooms._open(
      _ref.child(id),
      agent: _rooms._agentName(agent, project),
      forked: fork ? forkRecords(forkOf(conversation), compactions) : const [],
    );
    return _ask(sub, callId: id, text: prompt, background: background);
  }

  @override
  Future<ShellResult> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) async {
    if (to == parentAddress && parent != null) return parent!.tell(text);
    if (await _reopenChild(to) case final sub?) {
      if (_children.at(to) case final working? when sub.room.state.isRunning) {
        return _steer(sub, working, callId: callId, text: text);
      }
      return _ask(sub, callId: callId, text: text, background: background);
    }
    final sessions = this.sessions;
    if (sessions != null && await sessions.has(to)) {
      await sessions.message(to, text);
      return ShellResult(
        returnCode: 0,
        output:
            "Sent to sub-session $to. How its turn ends reaches you as a "
            "report.",
      );
    }
    return ShellResult.failed(_unknown(to));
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
            _postReport(sub, callId, answer);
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
    if (_children._asked.containsKey(id)) {
      if (_children.at(id) == null) {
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
    return ShellResult.failed(_unknown(id));
  }

  @override
  Future<ShellResult?> resume(String id, {required String callId}) async {
    final sub = await _reopenChild(id);
    final chat = sub?.room.state.chat;
    if (sub == null || chat == null) return null;
    final reply = replyTo(chat.messages, callId);
    // Only where the sub-agent's last message is this call's answer, cut
    // off: a call queued behind another never began its own.
    if (reply == null || chat.messages.last != reply || !chat.unfinished) {
      return null;
    }
    final asked = chat.messages.firstWhereOrNull((m) => m.id == callId);
    _children.asked(sub, callId: callId, prompt: asked?.plainText ?? "");
    return _waitFor(sub, sub.room.resumeAnswering(callId));
  }

  /// Carry on, in the background, each sub-agent whose call was answered at
  /// once but whose transcript the app's going left open: its answer is the
  /// report it would have been. One whose call was never answered is the
  /// foreground's, which [resume] carries on.
  Future<void> _carryOnBackground() async {
    final answered = {
      for (final message in conversation)
        for (final part in message.parts.whereType<ToolResultPart>())
          part.result.callId,
    };
    final subs = await Future.wait(
      _started.where(answered.contains).map(_reopenChild),
    );
    for (final sub in subs.nonNulls) {
      final chat = sub.room.state.chat;
      if (chat == null || sub.room.state.isRunning) continue;
      if (!chat.unfinished || chat.messages.length < 2) continue;
      final asked = chat.messages[chat.messages.length - 2];
      // A call the conversation still owes an answer is [resume]'s.
      if (!answered.contains(asked.id)) continue;
      _children.asked(
        sub,
        callId: asked.id,
        prompt: asked.plainText,
        background: true,
      );
      _inBackground(sub, asked.id, () => sub.room.resumeAnswering(asked.id));
    }
  }

  /// [text] said to [sub] as the call [callId], and its answer as the
  /// call's result — or, in the [background], word that it started, the
  /// answer posted to this conversation's inbox when it lands.
  Future<ShellResult> _ask(
    _SubAgent sub, {
    required String callId,
    required String text,
    required bool background,
  }) async {
    final inBackground = background && _runsInBackground;
    _children.asked(
      sub,
      callId: callId,
      prompt: text,
      background: inBackground,
    );
    if (!inBackground) return _waitFor(sub, sub.ask(callId, text));
    _inBackground(sub, callId, () => sub.ask(callId, text));
    return ShellResult(
      returnCode: 0,
      output: startedInBackground(sub.id, sub.agent),
    );
  }

  /// [answer], run in one of the chat's background places, reported to this
  /// conversation as the answer to [callId] once it lands. One whose wait
  /// was taken away reports that it was stopped.
  void _inBackground(
    _SubAgent sub,
    String callId,
    Future<Answer> Function() answer,
  ) => unawaited(
    _children.slots
        .hold(sub.id, answer)
        .catchError(
          (Object _) => const Answer.none(),
          test: (e) => e is SlotDropped,
        )
        .then((answer) => _postReport(sub, callId, answer))
        .catchError((Object e) {
          logFailure("subagents", "no report from ${sub.id}", e);
        }),
  );

  /// [answer] as the result of a call that waits on [sub], whom this turn's
  /// stop stops meanwhile.
  Future<ShellResult> _waitFor(_SubAgent sub, Future<Answer> answer) async {
    _waitedOn.add(sub.room);
    try {
      return (await answer).resultFor(sub.who);
    } finally {
      _waitedOn.remove(sub.room);
    }
  }

  /// [answer], to the call [callId] that nobody waited on, posted to this
  /// conversation's inbox.
  void _postReport(_SubAgent sub, String callId, Answer answer) {
    final result = answer.resultFor(sub.who);
    _rooms._report(
      _ref,
      SubAgentReport(
        agentId: sub.id,
        agent: sub.agent,
        callId: callId,
        output: [
          result.output,
          ?result.exceptionInfo,
        ].where((s) => s.trim().isNotEmpty).join("\n"),
        failed: result.returnCode != 0,
        // Whoever stopped it knows: its parent's stop, or the chat's going.
        stopped: answer.end == TurnEnd.aborted,
      ),
    );
  }

  /// The ids of the sub-agents this conversation started: transcripts are
  /// kept by id alone, whoever started them, so one is this conversation's
  /// only where it started it — this run, or in a `task` it holds.
  Set<String> get _started => {..._children._asked.keys, ..._tasked};

  /// The ids of the `task` calls in [conversation], which is the turn's own
  /// and does not change.
  late final _tasked = {
    for (final message in conversation)
      for (final part in message.parts.whereType<ToolCallPart>())
        if (part.toolCall.name == taskToolName) part.toolCall.id,
  };

  /// Sub-agent [id], where this conversation started it.
  Future<_SubAgent?> _reopenChild(String id) async =>
      _children._asked.containsKey(id) || _tasked.contains(id)
      ? _rooms._reopen(_ref.child(id))
      : null;

  String _unknown(String id) {
    final known = _started.toList();
    return "No sub-agent${sessions == null ? "" : " or sub-session"} is "
        "called $id."
        "${known.isEmpty ? "" : " This conversation's are: "
                  "${known.join(", ")}."}";
  }

  /// Interrupted rather than stopped where the app is going away, so
  /// carrying this turn on carries them on.
  @override
  Future<void> cancel() async {
    final waited = [..._waitedOn];
    _waitedOn.clear();
    await Future.wait(
      waited.map((room) => _rooms._leaving ? room.interrupt() : room.abort()),
    );
  }
}

/// What sub-agent [id] answers to a call it got in the background: the
/// call's own result, said at once.
String startedInBackground(String id, String agent) =>
    "Sub-agent $id (@$agent) is working in the background. Its report "
    "reaches you when it finishes; `$sendMessageToolName` to $id tells it "
    "more.";
