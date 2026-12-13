import "../model/conversation_ref.dart";
import "tools/agent_tool.dart" show AgentCapabilities;

/// Where a turn sits, and what follows from it. A chat's own conversation
/// has the user beside it: approvals and questions reach them, and memory,
/// the instruction files, the browser and background jobs are its. A
/// sub-agent's has nobody: it runs unattended over one-shot commands and
/// starts no sub-agents of its own. The one place the two kinds of turn
/// differ in the backend.
sealed class TurnSeat {
  const TurnSeat();

  factory TurnSeat.of(ConversationRef ref) =>
      ref.isChat ? const ChatSeat() : const SubAgentSeat();

  /// What this turn is offered, of what [turn] allows.
  AgentCapabilities offered(AgentCapabilities turn);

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
  AgentCapabilities offered(AgentCapabilities turn) => turn;

  @override
  bool get attended => true;
}

final class SubAgentSeat extends TurnSeat {
  const SubAgentSeat();

  @override
  AgentCapabilities offered(AgentCapabilities turn) => turn.unattended();

  @override
  bool get attended => false;
}
