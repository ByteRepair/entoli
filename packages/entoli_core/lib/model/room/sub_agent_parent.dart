part of "sub_agent_rooms.dart";

/// Whoever started a conversation, as the conversation reaches them with
/// `send_message` to [parentAddress].
sealed class _Parent {
  const _Parent(this._registry);

  final SubAgentRooms _registry;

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
    _registry.report(parent, ParentMessage(from: from, id: id, text: text));
    return ShellResult(returnCode: 0, output: "Sent. $heard");
  }
}

/// A sub-agent's parent: the conversation whose `task` started it, which
/// waits on it unless it runs in the background.
final class _ParentAgent extends _Parent {
  const _ParentAgent(super._registry, this._ref);

  final ConversationRef _ref;

  @override
  Future<ShellResult> tell(String text) async {
    final id = _ref.agentId!;
    final agent = _registry._subAgents[_ref]?.agent ?? SubAgentRooms._general;
    return _post(
      _ref.parent!,
      from: _named(id, agent),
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
  const _ParentSession(super._registry, this._ref, this._chatId);

  final ConversationRef _ref;
  final String _chatId;

  @override
  Future<ShellResult> tell(String text) async {
    final id = _ref.chatId;
    final title = (await _registry._repo.loadState(id))?.title ?? "";
    return _post(
      ConversationRef.chat(_chatId),
      from: 'Sub-session $id ("$title")',
      id: id,
      text: text,
      heard: "It hears it at its next step, or now where it is idle.",
    );
  }
}
