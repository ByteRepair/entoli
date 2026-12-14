import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueNotifier;

import "package:collection/collection.dart";

import "../agent_backend.dart" show sendMessageToolName, taskToolName;
import "../answer.dart";
import "../background_report.dart";
import "../chat_log.dart" show ChatRecord, TurnEnd, TurnEndRecord, replay;
import "../chat_repository.dart";
import "../conversation_ref.dart";
import "../delegation.dart";
import "../fifo_limit.dart";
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

  /// The app is going away: a sub-agent is interrupted rather than stopped,
  /// and nobody is left to hear a report.
  bool _leaving = false;

  /// Chat [chatId]'s own sub-agents at work.
  ChatSubAgents of(String chatId) => _childrenOf(ConversationRef.chat(chatId));

  _Children _childrenOf(ConversationRef parent) =>
      _children.putIfAbsent(parent, () => _Children(this, parent));

  /// What [ref]'s turn hands work to. [conversation] is that turn's, up to
  /// and including what it was asked, for a fork to copy; [parentChat] is
  /// the chat that started [ref]'s chat as a sub-session. Sub-sessions go
  /// one level down: only a chat no other started is given [sessions].
  Delegation delegationFor(
    ConversationRef ref, {
    required String? project,
    required List<Message> conversation,
    List<ConversationCompaction> compactions = const [],
    String? parentChat,
    SubSessions? sessions,
  }) {
    return _TurnDelegation(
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
  }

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
    _children[ref.parent!]?.list(ref.agentId!);
    final sub = _rooms[ref];
    if (sub == null) return;
    if (state.isRunning) sub.stopPending();
    _children[ConversationRef.chat(ref.chatId)]?.asking(sub, [
      for (final list in state.approvals.values)
        for (final approval in list)
          approval.copyWith(asker: "@${sub.agent} ${sub.id}"),
    ]);
  }

  /// Post [report] to [to]'s inbox, and see that someone hears it: a chat it
  /// wakes is opened, a sub-agent reads it at its next step. Nothing is
  /// posted where the app is going or the chat is gone — deleted this run,
  /// or before it, which only the disk knows.
  void report(ConversationRef to, BackgroundReport report) {
    if (_closedTo(to)) return;
    if (!to.isChat || report.notification == null) {
      return _repo.inboxOf(to).post(report);
    }
    unawaited(
      _repo
          .loadState(to.chatId)
          .then((chat) {
            if (chat == null || _closedTo(to)) return;
            // Opened first, so the room is listening as the report lands.
            openChat(to.chatId);
            _repo.inboxOf(to).post(report);
          })
          .catchError((Object e) {
            logFailure("subagents", "no report to ${to.chatId}", e);
          }),
    );
  }

  bool _closedTo(ConversationRef to) => _leaving || _repo.inboxOf(to).closed;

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

  /// Let go of the chats [event] says are gone.
  void hear(RepoEvent event) {
    final gone = switch (event) {
      Deleted(:final chatId) => [chatId],
      ProjectsChanged(:final deleted) => deleted,
      _ => const <String>[],
    };
    for (final id in gone) {
      unawaited(closeChat(id));
    }
  }

  /// Let go of every room in [chatId]: the chat is gone.
  Future<void> closeChat(String chatId) async {
    final refs = [
      for (final ref in _rooms.keys)
        if (ref.chatId == chatId) ref,
    ];
    // Let go of first: nothing the stops below change makes them again.
    _children.removeWhere((ref, children) {
      if (ref.chatId != chatId) return false;
      children.close();
      return true;
    });
    for (final ref in refs) {
      final room = _rooms.remove(ref)!.room;
      await room.abort();
      room.dispose();
    }
  }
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

  Future<void> _inTurn = Future.value();

  /// By call, the stop of a turn that waited on it before the call's own
  /// turn began: applied as it starts, or the call never asked.
  final _pendingStops = <String, _PendingStop>{};

  /// Completes as a stop becomes pending, so an ask waiting on a compaction
  /// looks again.
  var _stopLanded = Completer<void>();

  /// Stop the turn answering [callId] the way the turn waiting on it was
  /// stopped: now where it runs, or as it starts where it has not begun.
  Future<void> stopFor(String callId, {required bool interrupt}) {
    if (room.state.isRunning) {
      return interrupt ? room.interrupt() : room.abort();
    }
    final pending = _pendingStops[callId] ??= _PendingStop(
      interrupt: interrupt,
    );
    _stopLanded.complete();
    _stopLanded = Completer<void>();
    return pending.done.future;
  }

  void stopPending() {
    final messages = room.state.chat?.messages ?? const <Message>[];
    // The turn running answers the say above its reply: another, queued
    // ahead of a stopped call, is no business of that call's stop.
    if (messages.length < 2) return;
    final pending = _pendingStops.remove(messages[messages.length - 2].id);
    if (pending == null) return;
    // A turn is marked running a step before it is in place to stop.
    pending.settle(
      Future.microtask(
        () => pending.interrupt ? room.interrupt() : room.abort(),
      ),
    );
  }

  /// Its wait on [callId] is over: a stop still pending for it has nothing
  /// left to stop.
  void waited(String callId) =>
      _pendingStops.remove(callId)?.settle(Future.value());

  bool _stopping(String callId) => _pendingStops.containsKey(callId);

  /// [answer], once what it was asked in the background before has been
  /// answered: two given places at once would otherwise be one turn, the
  /// second steered into the first.
  Future<Answer> inTurn(Future<Answer> Function() answer) {
    final mine = _inTurn.then((_) => answer());
    _inTurn = mine.then((_) {}, onError: (Object _) {});
    return mine;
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
  Future<Answer?> answered(ChatRepository repo, String callId) async {
    if (room.state.isRunning) return null;
    final reply = replyTo(room.state.chat?.messages ?? const [], callId);
    if (reply == null) return null;
    final end = (await repo.subAgentRecords(ref.chatId, ref.agentId!))
        .whereType<TurnEndRecord>()
        .lastWhereOrNull((record) => record.messageId == reply.id);
    return end == null ? null : Answer(reply, end.reason);
  }

  /// The call [callId] was stopped before it began answering [prompt].
  Future<void> stoppedBefore(String callId, String prompt) =>
      room.withdraw(_say(callId, prompt));

  /// Whether it was ever asked the call [callId].
  bool asks(String callId) =>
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
    // Stopped while it waited: never asked.
    while (!_stopping(callId)) {
      final compacting = _compacting;
      if (compacting == null) return room.ask(_say(callId, text));
      await Future.any([compacting, _stopLanded.future]);
    }
    return const Answer.none();
  }

  Message _say(String callId, String text) => Message(
    id: callId,
    role: MessageRole.user,
    createdAt: DateTime.now(),
    parts: [MessagePart.text(text: text)],
    addressees: ["@$agent"],
  );
}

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

  /// Sub-agent [id], where [_parent] started it: in [conversation], or
  /// asked since.
  Future<_SubAgent?> reopen(String id, List<Message> conversation) async =>
      _asked.containsKey(id) || taskIds(conversation).contains(id)
      ? _registry._reopen(_parent.child(id))
      : null;

  /// [sub], cut off answering [asked], answering it to the end.
  Future<Answer> carryOn(_SubAgent sub, Message asked) {
    this.asked(sub, callId: asked.id, prompt: asked.plainText);
    return sub.room.resumeAnswering(asked.id);
  }

  var _carriedOn = false;

  /// Carry on, once a launch, the work a chat had in the background when
  /// the app went — each call answered at once — its answer the report it
  /// would have been: a sub-agent cut off is resumed, and one still waiting
  /// for a place is asked again. A call [conversation] still owes an answer
  /// is the foreground's, which the turn carrying that call on resumes.
  @override
  Future<void> carryOnBackground(List<Message> conversation) async {
    if (!_parent.isChat || _carriedOn || _registry._leaving) return;
    _carriedOn = true;
    final results = {
      for (final message in conversation)
        for (final part in message.parts.whereType<ToolResultPart>())
          part.result.callId: part.result,
    };
    final answered = results.keys.toSet();
    final tasks = [
      for (final message in conversation)
        for (final part in message.parts.whereType<ToolCallPart>())
          if (part.toolCall.name == taskToolName &&
              answered.contains(part.toolCall.id))
            part.toolCall,
    ];
    for (final task in tasks) {
      final sub = await reopen(task.id, conversation);
      if (sub?.cutOff case final asked? when answered.contains(asked.id)) {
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
      } else if (sub == null || !sub.asks(task.id)) {
        await _askAgain(task, results[task.id]!, sub);
      }
    }
  }

  /// [task], a call started in the background — answered so — whose
  /// sub-agent never began it, still waiting for a place when the app went,
  /// asked again. A wait stopped is written down as it ends, so only one the
  /// app's going cut off is here.
  Future<void> _askAgain(
    ToolCall task,
    ToolResult answer,
    _SubAgent? opened,
  ) async {
    final args = jsonDecode(task.argumentsJson ?? "{}");
    final prompt = args is Map ? args["prompt"] : null;
    final named = startedAs(task.id, answer);
    if (prompt is! String || named == null) return;
    try {
      final sub =
          opened ?? await _registry._open(_parent.child(task.id), agent: named);
      asked(sub, callId: task.id, prompt: prompt, background: true);
      inBackground(sub, task.id, prompt, () => sub.ask(task.id, prompt));
    } catch (e) {
      logFailure("subagents", "could not ask ${task.id} again", e);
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
        info != null && ((_rooms[id]?.state.isRunning ?? false) || _waits(id));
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

  /// Its chat is gone: no wait is given a place, and nothing is listed.
  void close() {
    slots.close();
    running.value = const [];
  }

  /// Whether a stop under way interrupts the ones its turn waits on.
  bool interrupts = false;

  @override
  Future<void> interrupting(Future<void> Function() stop) async {
    interrupts = true;
    try {
      await stop();
    } finally {
      interrupts = false;
    }
  }

  @override
  Future<void> stop(String id) async {
    if (slots.dropWhere((wait) => wait.id == id)) return;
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
  void report(ConversationRef to, BackgroundReport report) =>
      _rooms.report(to, report);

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
    _rooms.report(parent, ParentMessage(from: from, id: id, text: text));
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
  final _waitedOn = <({_SubAgent sub, String callId})>{};

  /// Set as this turn is stopped: a sub-agent it would ask after that is
  /// never asked.
  bool _stopped = false;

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
    return ShellResult.failed(await _unknown(to));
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
    return ShellResult.failed(await _unknown(id));
  }

  @override
  Future<ShellResult?> resume(String id, {required String callId}) async {
    final sub = await _reopenChild(id);
    if (sub == null) return null;
    if (sub.cutOff case final asked? when asked.id == callId) {
      return _waitFor(sub, callId, () => _children.carryOn(sub, asked));
    }
    // Finished as the turn waiting on it was cut off.
    return (await sub.answered(_rooms._repo, callId))?.resultFor(sub.who);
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
    if (_stopped) return _notAsked(sub);
    final inBackground = background && _runsInBackground;
    _children.asked(
      sub,
      callId: callId,
      prompt: text,
      background: inBackground,
    );
    if (!inBackground) {
      return _waitFor(sub, callId, () => sub.ask(callId, text));
    }
    _children.inBackground(sub, callId, text, () => sub.ask(callId, text));
    return ShellResult(
      returnCode: 0,
      output: startedInBackground(sub.id, sub.agent),
    );
  }

  /// [answer] as the result of a call that waits on [sub], whom this turn's
  /// stop stops meanwhile.
  Future<ShellResult> _waitFor(
    _SubAgent sub,
    String callId,
    Future<Answer> Function() answer,
  ) async {
    if (_stopped) return _notAsked(sub);
    final wait = (sub: sub, callId: callId);
    _waitedOn.add(wait);
    try {
      return (await answer()).resultFor(sub.who);
    } finally {
      _waitedOn.remove(wait);
      sub.waited(callId);
    }
  }

  ShellResult _notAsked(_SubAgent sub) =>
      ShellResult.failed("${sub.who} was not asked: the turn stopped.");

  /// The ids of the sub-agents this conversation started: transcripts are
  /// kept by id alone, whoever started them, so one is this conversation's
  /// only where it started it — this run, or in a `task` it holds.
  Set<String> get _started => {
    ..._children._asked.keys,
    ...taskIds(conversation),
  };

  Future<_SubAgent?> _reopenChild(String id) =>
      _children.reopen(id, conversation);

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
    final interrupt = _rooms._leaving || _children.interrupts;
    final waited = [..._waitedOn];
    _waitedOn.clear();
    await Future.wait(
      waited.map((w) => w.sub.stopFor(w.callId, interrupt: interrupt)),
    );
  }
}

/// What sub-agent [id] answers to a call it got in the background: the
/// call's own result, said at once.
String startedInBackground(String id, String agent) =>
    "Sub-agent $id (@$agent) is working in the background. Its report "
    "reaches you when it finishes; `$sendMessageToolName` to $id tells it "
    "more.";

/// The agent [result] says sub-agent [id] started as in the background;
/// null where it does not say that.
String? startedAs(String id, ToolResult result) {
  final head = "Sub-agent $id (@";
  final tail = startedInBackground(id, "").substring(head.length);
  final said = result.output;
  if (result.returnCode != 0 ||
      !said.startsWith(head) ||
      !said.endsWith(tail) ||
      said.length <= head.length + tail.length) {
    return null;
  }
  return said.substring(head.length, said.length - tail.length);
}

/// The ids of the `task` calls in [conversation]: the sub-agents it started.
Set<String> taskIds(List<Message> conversation) => {
  for (final message in conversation)
    for (final part in message.parts.whereType<ToolCallPart>())
      if (part.toolCall.name == taskToolName) part.toolCall.id,
};

/// A stop waiting for the turn answering its call to begin.
final class _PendingStop {
  _PendingStop({required this.interrupt});

  /// True interrupts, false aborts.
  final bool interrupt;

  /// Completes once the stop is applied or has nothing left to stop.
  final done = Completer<void>();

  void settle(Future<void> stop) => unawaited(stop.whenComplete(done.complete));
}
