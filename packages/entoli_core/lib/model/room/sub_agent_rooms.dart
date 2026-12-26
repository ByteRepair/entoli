import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;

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
import "../prompt_library.dart" show nameOf;
import "../shell.dart" show ShellResult;
import "../sub_agent_log.dart" show replyTo;
import "../sub_agents.dart";
import "../sub_sessions.dart";
import "../tool_arg.dart" show decodeArgs;
import "../turn_action.dart";
import "chat_room.dart";
import "room_state.dart";

part "sub_agent.dart";
part "sub_agent_children.dart";
part "sub_agent_delegation.dart";
part "sub_agent_parent.dart";

/// Every sub-agent's room, by its conversation: built the first time one is
/// started or spoken to, and kept while its chat is, so one in the background
/// outlives the turn that started it and a message to it later finds what it
/// said. A sub-agent's room is a [ChatRoom] like a chat's, its host this
/// registry rather than a page. See "Sub-agents" in
/// `packages/entoli_core/lib/agent/subagents.md`.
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

  final _subAgents = <ConversationRef, _SubAgent>{};
  final _children = <ConversationRef, _Children>{};

  /// The app is going away: a sub-agent is interrupted rather than stopped,
  /// and nobody is left to hear a report.
  bool _leaving = false;

  ChatSubAgents of(String chatId) => _childrenOf(ConversationRef.chat(chatId));

  _Children _childrenOf(ConversationRef parent) =>
      _children.putIfAbsent(parent, () => _Children(this, parent));

  /// What [ref]'s turn hands work to. [conversation] is that turn's, up to
  /// and including what it was asked, for a fork to copy; [parentChat] is
  /// the chat that started [ref]'s chat as a sub-session; [participant] is
  /// who answers the turn, and owns a chat's sub-agents. Sub-sessions go
  /// one level down: only a chat no other started, outside an Omada room, is
  /// given [sessions].
  Delegation delegationFor(
    ConversationRef ref, {
    required String? project,
    required List<Message> conversation,
    List<ConversationCompaction> compactions = const [],
    String? parentChat,
    required String participant,
    bool omada = false,
    SubSessions? sessions,
  }) {
    return _TurnDelegation(
      this,
      ref,
      project: project,
      conversation: conversation,
      compactions: compactions,
      owner: omada && ref.isChat ? participant : null,
      // A member's sub-agent cannot message the room back: the room shares
      // one inbox between its members. A nested sub-agent's parent is the
      // sub-agent it belongs to, which is the member's alone.
      parent: switch (ref.parent) {
        final parent? when !omada || !parent.isChat => _ParentAgent(this, ref),
        null when parentChat != null && !omada => _ParentSession(
          this,
          ref,
          parentChat,
        ),
        _ => null,
      },
      sessions: ref.isChat && parentChat == null && !omada ? sessions : null,
    );
  }

  /// Sub-agent [ref], running as `@`[agent], its room loaded; its
  /// transcript is begun with [forked] where there is none yet.
  Future<_SubAgent> _open(
    ConversationRef ref, {
    required String agent,
    List<ChatRecord> forked = const [],
  }) async {
    if (_subAgents[ref] case final open?) return open.ready;
    if (forked.isNotEmpty &&
        (await _repo.subAgentRecords(ref.chatId, ref.agentId!)).isEmpty) {
      await _repo.appendTo(ref, forked);
    }
    // A second open of the same id while the first awaited.
    final open = _subAgents[ref] ??= _SubAgent(
      ref,
      ChatRoom(ref, _repo, _SubAgentHost(this, ref, agent)),
      agent,
      _repo,
    );
    return open.ready;
  }

  /// Sub-agent [ref] where it has a transcript to open, as whoever wrote its
  /// replies; null where it never ran.
  Future<_SubAgent?> _reopen(ConversationRef ref) async {
    if (_subAgents[ref] case final open?) return open.ready;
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
    final sub = _subAgents[ref];
    if (sub == null) return;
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
    _reporting = _reporting.then((_) => _wake(to, report));
  }

  /// The reports that wake a chat, one at a time: each reads the disk first,
  /// and a later one must not get there before it.
  Future<void> _reporting = Future.value();

  Future<void> _wake(ConversationRef to, BackgroundReport report) async {
    try {
      final chat = await _repo.loadState(to.chatId);
      if (chat == null || _closedTo(to)) return;
      // Opened first, so the room is listening as the report lands.
      openChat(to.chatId);
      _repo.inboxOf(to).post(report);
    } catch (e) {
      logFailure("subagents", "no report to ${to.chatId}", e);
    }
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
    await Future.wait(_subAgents.values.map((sub) => sub.room.interrupt()));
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
      for (final ref in _subAgents.keys)
        if (ref.chatId == chatId) ref,
    ];
    // Let go of first: nothing the stops below change makes them again.
    _children.removeWhere((ref, children) {
      if (ref.chatId != chatId) return false;
      children.close();
      return true;
    });
    for (final ref in refs) {
      final room = _subAgents.remove(ref)!.room;
      await room.abort();
      room.dispose();
    }
  }
}

/// A sub-agent's room's host: nobody watches it, and what it does reaches
/// its parent through the registry.
class _SubAgentHost implements RoomHost {
  _SubAgentHost(this._registry, this._ref, String agent)
    : settings = SoloSettings(_registry._repo.libraryOf, lead: agent);

  final SubAgentRooms _registry;
  final ConversationRef _ref;

  @override
  final RoomSettings settings;

  @override
  void report(ConversationRef to, BackgroundReport report) =>
      _registry.report(to, report);

  @override
  void stateChanged(ChatViewState state) => _registry._changed(_ref, state);

  @override
  void firstSaid(String text) {}

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) async {}

  @override
  void settledDone() => _registry._subAgents[_ref]?.compactIfFull();

  @override
  ChatSubAgents get subAgents => _registry._childrenOf(_ref);
}
