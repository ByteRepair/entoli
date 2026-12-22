import "package:flutter/foundation.dart" show immutable, listEquals;

/// Where a conversation is: a chat, or a sub-agent's transcript inside one; a
/// sub-agent is addressed by the path of sub-agents down to it, since its depth
/// decides whether it may start more.
@immutable
class ConversationRef {
  const ConversationRef.chat(this.chatId) : agents = const [];

  const ConversationRef._(this.chatId, this.agents);

  final String chatId;

  /// The sub-agent ids from the chat down to this one, outermost first;
  /// empty for the chat itself.
  final List<String> agents;

  bool get isChat => agents.isEmpty;

  int get depth => agents.length;

  String? get agentId => isChat ? null : agents.last;

  ConversationRef child(String id) =>
      ConversationRef._(chatId, [...agents, id]);

  ConversationRef? get parent => isChat
      ? null
      : ConversationRef._(chatId, agents.sublist(0, agents.length - 1));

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
