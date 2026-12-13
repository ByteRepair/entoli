import "dart:async";

import "package:flutter/foundation.dart" show ValueNotifier;

import "../agent_backend.dart" show sendMessageToolName;
import "../background_report.dart";
import "../chat_log.dart" show TurnEnd, recordsOf, replay;
import "../chat_repository.dart";
import "../conversation_ref.dart";
import "../delegation.dart";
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

/// Every sub-agent's room: built the first time one is started or spoken to,
/// and kept while its chat is, so one in the background outlives the turn
/// that started it and a message to it later finds what it said. A
/// sub-agent's room is a [ChatRoom] like a chat's, its host this registry
/// rather than a page. Sub-agents do not nest: each is its chat's. See
/// "Sub-agents" in `packages/entoli_core/lib/agent/AGENTS.md`.
class SubAgentRooms {
  SubAgentRooms(this._repo, {required this.openChat});

  final ChatRepository _repo;

  /// Opens a chat's room where none is, so a report posted while nobody had
  /// the chat open still wakes its agent.
  final void Function(String chatId) openChat;

  final _rooms = <ConversationRef, _SubAgent>{};
  final _children = <String, _Children>{};

  /// Chat [chatId]'s sub-agents at work.
  ChatSubAgents of(String chatId) => _childrenOf(chatId);

  _Children _childrenOf(String chatId) =>
      _children.putIfAbsent(chatId, _Children.new);

  /// What [ref]'s turn hands work to: a chat's delegates, a sub-agent's
  /// only reports to its chat. [conversation] is the turn's, up to and
  /// including what it was asked, for a fork to copy; [parentChat] is the
  /// chat that started this one as a sub-session.
  Delegation delegationFor(
    ConversationRef ref, {
    required String? project,
    required List<Message> conversation,
    String? parentChat,
    SubSessions? sessions,
  }) => ref.isChat
      ? _ChatDelegation(
          this,
          ref.chatId,
          project: project,
          conversation: conversation,
          parentChat: parentChat,
          sessions: sessions,
        )
      : _SubAgentDelegation(this, ref);

  /// Sub-agent [ref], running as `@`[agent], its room loaded; its
  /// transcript is begun with [forked] where there is none yet.
  Future<_SubAgent> _open(
    ConversationRef ref, {
    required String agent,
    List<Message> forked = const [],
  }) async {
    if (_rooms[ref] case final open?) return open.ready;
    if (forked.isNotEmpty &&
        (await _repo.subAgentRecords(ref.chatId, ref.agentId!)).isEmpty) {
      await _repo.appendTo(ref, recordsOf(forked));
    }
    // A second open of the same id while the first awaited.
    final open = _rooms[ref] ??= _SubAgent(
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

  void _changed(ConversationRef ref, ChatViewState state) =>
      _childrenOf(ref.chatId).track(ref.agentId!, running: state.isRunning);

  /// Say [text] to chat [chatId] as [from], who is answered by [id].
  ShellResult _tellParent(
    String chatId, {
    required String from,
    required String id,
    required String text,
  }) {
    _report(chatId, ParentMessage(from: from, id: id, text: text));
    return const ShellResult(
      returnCode: 0,
      output:
          "Sent to the agent that started you. What it answers reaches you "
          "at your next step.",
    );
  }

  /// Post [report] to chat [chatId]'s inbox, and see that someone hears it.
  void _report(String chatId, BackgroundReport report) {
    // Opened first, so the room is listening as the report lands.
    openChat(chatId);
    _repo.inboxOf(ConversationRef.chat(chatId)).post(report);
  }

  /// Let go of every room in [chatId]: the chat is gone.
  Future<void> closeChat(String chatId) async {
    final refs = [
      for (final ref in _rooms.keys)
        if (ref.chatId == chatId) ref,
    ];
    for (final ref in refs) {
      final room = _rooms.remove(ref)!.room;
      await room.abort();
      room.dispose();
    }
    _children.remove(chatId);
  }
}

/// A sub-agent: its room, and the agent it runs as.
class _SubAgent {
  _SubAgent(this.room, this.agent);

  final ChatRoom room;
  final String agent;

  Future<_SubAgent> get ready => room.loaded.then((_) => this);
}

/// One chat's sub-agents at work: what its room shows and what its Stop
/// reaches.
class _Children implements ChatSubAgents {
  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  /// What each was last asked, by id: what the list shows of one at work.
  final _asked = <String, RunningSubAgent>{};

  /// The ones stopped by [stop], whose answer says so.
  final _stopped = <String>{};

  /// The rooms, to stop: set by the registry as each opens.
  final _rooms = <String, ChatRoom>{};

  void asked(RunningSubAgent info, ChatRoom room) {
    _asked[info.id] = info;
    _rooms[info.id] = room;
    _stopped.remove(info.id);
  }

  /// Sub-agent [id]'s room is working, or has stopped.
  void track(String id, {required bool running}) {
    final rest = [
      for (final r in this.running.value)
        if (r.id != id) r,
    ];
    final info = _asked[id];
    this.running.value = running && info != null ? [...rest, info] : rest;
  }

  /// Whether [stop] ended [id]'s run, once: the answer it owes says so.
  bool wasStopped(String id) => _stopped.remove(id);

  @override
  Future<void> stop(String id) async {
    final room = _rooms[id];
    if (room == null || !room.state.isRunning) return;
    _stopped.add(id);
    await room.abort();
  }
}

/// A sub-agent's room's host: nobody watches it, it answers as its agent
/// alone, and what it does reaches its chat through the registry.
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
  void settledDone() {}

  @override
  ChatSubAgents get subAgents => const NoSubAgents();
}

/// What one turn of chat [_chatId] hands work to: its sub-agents, over the
/// registry's rooms, and its sub-sessions.
class _ChatDelegation implements Delegation {
  _ChatDelegation(
    this._rooms,
    this._chatId, {
    required this.project,
    required this.conversation,
    this.parentChat,
    this.sessions,
  });

  final SubAgentRooms _rooms;
  final String _chatId;
  final String? project;
  final String? parentChat;
  final List<Message> conversation;
  final SubSessions? sessions;

  /// The sub-agents this turn waits on, which its stop stops. One in the
  /// background is the conversation's, not the turn's, and runs on.
  final _waitedOn = <ChatRoom>{};

  @override
  bool get startsSessions => sessions != null;

  @override
  bool get hasParent => parentChat != null;

  ConversationRef _subAgent(String id) => ConversationRef.subAgent(_chatId, id);

  @override
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) async {
    final sub = await _rooms._open(
      _subAgent(id),
      agent: _rooms._agentName(agent, project),
      forked: fork ? forkOf(conversation) : const [],
    );
    return _ask(sub, id: id, callId: id, text: prompt, background: background);
  }

  @override
  Future<ShellResult> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) async {
    final parentChat = this.parentChat;
    if (to == parentAddress && parentChat != null) {
      final title = (await _rooms._repo.loadState(_chatId))?.title ?? "";
      return _rooms._tellParent(
        parentChat,
        from: 'Sub-session $_chatId ("$title")',
        id: _chatId,
        text: text,
      );
    }
    final sessions = this.sessions;
    if (sessions != null &&
        (await sessions.list()).any((chat) => chat.id == to)) {
      await sessions.message(to, text);
      return ShellResult(
        returnCode: 0,
        output:
            "Sent to sub-session $to. How its turn ends reaches you as a "
            "report.",
      );
    }
    final sub = await _rooms._reopen(_subAgent(to));
    if (sub == null) return ShellResult.failed(_unknown(to));
    if (sub.room.state.isRunning) {
      // Read at its next step: the call is answered now, and what it says
      // back reaches this conversation as a report.
      unawaited(
        _ask(sub, id: to, callId: callId, text: text, background: true),
      );
      return ShellResult(
        returnCode: 0,
        output:
            "Sub-agent $to (@${sub.agent}) is working: it reads this at its "
            "next step, and its answer reaches you as a report.",
      );
    }
    return _ask(
      sub,
      id: to,
      callId: callId,
      text: text,
      background: background,
    );
  }

  @override
  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  }) => sessions!.start(title: title, prompt: prompt, fork: fork);

  @override
  Future<ShellResult> stop(String id) async {
    final children = _rooms._childrenOf(_chatId);
    if (children._asked.containsKey(id)) {
      if (!children.running.value.any((r) => r.id == id)) {
        return ShellResult(returnCode: 0, output: "Sub-agent $id is idle.");
      }
      await children.stop(id);
      return ShellResult(returnCode: 0, output: "Stopped sub-agent $id.");
    }
    final sessions = this.sessions;
    if (sessions != null &&
        (await sessions.list()).any((chat) => chat.id == id)) {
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
    final sub = await _rooms._reopen(_subAgent(id));
    final chat = sub?.room.state.chat;
    if (sub == null || chat == null) return null;
    final room = sub.room;
    final reply = replyTo(chat.messages, callId);
    // Only where the sub-agent's last message is this call's answer, cut
    // off: a call queued behind another never began its own.
    if (reply == null || chat.messages.last != reply || !chat.unfinished) {
      return null;
    }
    _rooms
        ._childrenOf(_chatId)
        .asked(
          RunningSubAgent(id: id, callId: callId, agent: sub.agent, prompt: ""),
          room,
        );
    _waitedOn.add(room);
    try {
      await room.resume();
      return _resultOf(await room.answerTo(callId), id: id);
    } finally {
      _waitedOn.remove(room);
    }
  }

  /// [text] said to [sub] as the call [callId], and its answer as the
  /// call's result — or, in the [background], word that it started, the
  /// answer posted to this conversation's inbox when it lands.
  Future<ShellResult> _ask(
    _SubAgent sub, {
    required String id,
    required String callId,
    required String text,
    required bool background,
  }) async {
    final _SubAgent(:room, :agent) = sub;
    final children = _rooms._childrenOf(_chatId);
    children.asked(
      RunningSubAgent(
        id: id,
        callId: callId,
        agent: agent,
        prompt: text,
        background: background,
      ),
      room,
    );
    final answer = room.ask(
      Message(
        id: callId,
        role: MessageRole.user,
        createdAt: DateTime.now(),
        parts: [MessagePart.text(text: text)],
        addressees: ["@$agent"],
      ),
    );
    if (background) {
      unawaited(
        answer.then((reply) {
          final result = _resultOf(reply, id: id);
          _rooms._report(
            _chatId,
            SubAgentReport(
              agentId: id,
              agent: agent,
              callId: callId,
              output: [
                result.output,
                ?result.exceptionInfo,
              ].where((s) => s.trim().isNotEmpty).join("\n"),
              failed: result.returnCode != 0,
              stopped: children.wasStopped(id),
            ),
          );
        }),
      );
      return ShellResult(returnCode: 0, output: startedInBackground(id, agent));
    }
    _waitedOn.add(room);
    try {
      return _resultOf(await answer, id: id);
    } finally {
      _waitedOn.remove(room);
    }
  }

  /// **What it said, off the record**: the reply whole, so one that was
  /// interrupted and carried on answers with both halves.
  static ShellResult _resultOf(Message? reply, {required String id}) {
    if (reply == null) {
      return ShellResult.failed("Sub-agent $id stopped before it answered.");
    }
    final said = reply.plainText.trim();
    final error = reply.parts.whereType<ErrorPart>().lastOrNull;
    if (error != null) return ShellResult.failed(error.message, output: said);
    if (said.isEmpty) {
      return const ShellResult.failed("The sub-agent produced no output.");
    }
    return ShellResult(returnCode: 0, output: said);
  }

  String _unknown(String id) {
    final known = _rooms._childrenOf(_chatId)._asked.keys.toList();
    return "No sub-agent${sessions == null ? "" : " or sub-session"} is "
        "called $id."
        "${known.isEmpty ? "" : " This chat's are: "
                  "${known.join(", ")}."}";
  }

  @override
  Future<void> cancel() async {
    final waited = [..._waitedOn];
    _waitedOn.clear();
    await Future.wait(waited.map((room) => room.abort()));
  }
}

/// What one turn of sub-agent [_ref] hands on: nothing, since sub-agents do
/// not nest, but a word to its chat.
class _SubAgentDelegation implements Delegation {
  _SubAgentDelegation(this._rooms, this._ref);

  final SubAgentRooms _rooms;
  final ConversationRef _ref;

  @override
  bool get startsSessions => false;

  @override
  bool get hasParent => true;

  @override
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) => throw UnsupportedError("A sub-agent is offered no task.");

  /// [text] to the chat, as a report heard at its next step or, where it is
  /// idle, as a wake. Nobody else is reachable: sub-agents do not talk to
  /// each other.
  @override
  Future<ShellResult> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) async {
    if (to != parentAddress) {
      return ShellResult.failed(
        'A sub-agent can message only "$parentAddress", the agent that '
        "started it.",
      );
    }
    final id = _ref.agentId!;
    final agent = _rooms._rooms[_ref]?.agent ?? SubAgentRooms._general;
    return _rooms._tellParent(
      _ref.chatId,
      from: "Sub-agent $id (@$agent)",
      id: id,
      text: text,
    );
  }

  @override
  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  }) => throw UnsupportedError("A sub-agent starts no sessions.");

  @override
  Future<ShellResult> stop(String id) =>
      throw UnsupportedError("A sub-agent has nothing to stop.");

  @override
  Future<ShellResult?> resume(String id, {required String callId}) async =>
      null;

  @override
  Future<void> cancel() async {}
}

/// What sub-agent [id] answers to a call it got in the background: the
/// call's own result, said at once.
String startedInBackground(String id, String agent) =>
    "Sub-agent $id (@$agent) is working in the background. Its report "
    "reaches you when it finishes; `$sendMessageToolName` to $id tells it "
    "more.";
