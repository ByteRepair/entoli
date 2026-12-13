import "package:flutter/foundation.dart" show immutable;

/// Where a conversation is: a chat, or one of its sub-agents, whose
/// transcript is `subagents/<agentId>.jsonl` in the chat. Sub-agents do not
/// nest, so a sub-agent's parent is always its chat.
@immutable
class ConversationRef {
  const ConversationRef.chat(this.chatId) : agentId = null;

  const ConversationRef.subAgent(this.chatId, String this.agentId);

  final String chatId;

  /// The sub-agent's id: the `task` call that started it, unique in the
  /// chat. Null for the chat.
  final String? agentId;

  bool get isChat => agentId == null;

  /// The chat a sub-agent answers to; null for the chat itself.
  ConversationRef? get parent => isChat ? null : ConversationRef.chat(chatId);

  /// One string per conversation, for a map's key.
  String get key => isChat ? chatId : "$chatId/$agentId";

  @override
  bool operator ==(Object other) =>
      other is ConversationRef &&
      other.chatId == chatId &&
      other.agentId == agentId;

  @override
  int get hashCode => Object.hash(chatId, agentId);

  @override
  String toString() => key;
}
