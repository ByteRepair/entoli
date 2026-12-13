import "package:flutter/foundation.dart" show immutable, listEquals;

/// Where a conversation is: a chat, or a sub-agent's transcript inside one.
/// A sub-agent is addressed by the path of sub-agents down to it, since what
/// it may do — delegate further, message whoever started it — depends on how
/// deep it is. Its transcript is `subagents/<agentId>.jsonl` in the chat
/// whatever the depth: an id is the `task` call that started it, unique in
/// the chat.
@immutable
class ConversationRef {
  const ConversationRef.chat(this.chatId) : agents = const [];

  const ConversationRef._(this.chatId, this.agents);

  final String chatId;

  /// The sub-agent ids from the chat down to this one, outermost first;
  /// empty for the chat itself.
  final List<String> agents;

  bool get isChat => agents.isEmpty;

  /// How many sub-agents down from the chat: 0 for the chat.
  int get depth => agents.length;

  /// The sub-agent's id; null for the chat.
  String? get agentId => isChat ? null : agents.last;

  /// Sub-agent [id], started by this conversation.
  ConversationRef child(String id) =>
      ConversationRef._(chatId, [...agents, id]);

  /// Whoever started this one; null for the chat.
  ConversationRef? get parent => isChat
      ? null
      : ConversationRef._(chatId, agents.sublist(0, agents.length - 1));

  /// One string per conversation, for a map's key.
  String get key => [chatId, ...agents].join("/");

  @override
  bool operator ==(Object other) =>
      other is ConversationRef &&
      other.chatId == chatId &&
      listEquals(other.agents, agents);

  @override
  int get hashCode => Object.hash(chatId, Object.hashAll(agents));

  @override
  String toString() => key;
}
