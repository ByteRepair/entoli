import "../model/agent_definition.dart";
import "../model/conversation_ref.dart";
import "tools/agent_tool.dart" show AgentCapabilities;

/// Where a turn sits, and what follows from it: a chat's own turn has the user
/// beside it and the chat's services for its own, a sub-agent's has nobody and
/// runs unattended over one-shot commands.
sealed class TurnSeat {
  const TurnSeat();

  /// [ref]'s seat, where sub-agents nest at most [maxDepth] below a chat.
  factory TurnSeat.of(ConversationRef ref, {required int maxDepth}) =>
      ref.isChat
      ? const ChatSeat()
      : SubAgentSeat(depth: ref.depth, maxDepth: maxDepth);

  /// What this turn is offered, of what [turn] allows, running as [agent].
  AgentCapabilities offered(
    AgentCapabilities turn, {
    required AgentDefinition agent,
  });

  /// Whether the user is there to answer it, and the chat's own services
  /// are its.
  bool get attended;

  /// Whether its commands run in a fresh subshell each, so that a fan-out's
  /// workers never share a directory or an environment.
  bool get oneShot => !attended;

  /// What [make] makes, where it is the chat's own — its goal, profile,
  /// triggers, settings, usage — and so this turn's only where attended.
  T? ifAttended<T extends Object>(T? Function() make) =>
      attended ? make() : null;
}

final class ChatSeat extends TurnSeat {
  const ChatSeat();

  @override
  AgentCapabilities offered(
    AgentCapabilities turn, {
    required AgentDefinition agent,
  }) => turn;

  @override
  bool get attended => true;
}

final class SubAgentSeat extends TurnSeat {
  const SubAgentSeat({required this.depth, required this.maxDepth});

  /// How many sub-agents down from the chat it is: 1 for a chat's own.
  final int depth;
  final int maxDepth;

  /// An agent with a `tools:` list starts none — one it started would run
  /// past that list — which `BuiltinAgent._offered` withholds for this seat
  /// as it does the chat's.
  @override
  AgentCapabilities offered(
    AgentCapabilities turn, {
    required AgentDefinition agent,
  }) => turn.unattended(delegates: depth < maxDepth);

  @override
  bool get attended => false;
}
