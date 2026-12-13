import "../model/agent_definition.dart";
import "../model/conversation_ref.dart";
import "builtin_options.dart";
import "tools/agent_tool.dart" show AgentCapabilities;

/// Where a turn sits, and what follows from it. A chat's own conversation
/// has the user beside it: approvals and questions reach them, and memory,
/// the instruction files, the browser and background jobs are its. A
/// sub-agent's has nobody: it runs unattended over one-shot commands, and
/// delegates further only while it is not as deep as sub-agents may nest,
/// and only where its agent's tools are not limited.
/// The one place the two kinds of turn differ in the backend.
sealed class TurnSeat {
  const TurnSeat();

  factory TurnSeat.of(ConversationRef ref, BuiltinOptions options) => ref.isChat
      ? const ChatSeat()
      : SubAgentSeat(
          agentId: ref.agentId!,
          depth: ref.depth,
          maxDepth: options.maxSubAgentDepth,
        );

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

  /// Whether it may start sub-sessions: chats of the user's own.
  bool get startsSessions => attended;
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
  const SubAgentSeat({
    required this.agentId,
    required this.depth,
    required this.maxDepth,
  });

  final String agentId;
  final int depth;
  final int maxDepth;

  /// An agent with a `tools:` list starts none: one it started would run
  /// past that list.
  @override
  AgentCapabilities offered(
    AgentCapabilities turn, {
    required AgentDefinition agent,
  }) => turn.unattended(delegates: depth < maxDepth && agent.tools == null);

  @override
  bool get attended => false;
}
