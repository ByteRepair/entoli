import "agent_backend.dart" show sendMessageToolName, taskToolName;
import "conversation_ref.dart";
import "models.dart" show ChatState, ConversationCompaction, Message, ToolCall;
import "shell.dart" show ShellResult;
import "tool_arg.dart";
import "turn_action.dart";

/// The name a sub-agent sends to, to reach whoever started it.
const parentAddress = "parent";

/// Who [call] waits on: the sub-agent a `task` starts, or whom a `send_message`
/// is said to; null where it waits on nobody.
String? waitsOn(ToolCall call) => switch (call.name) {
  taskToolName => call.id,
  sendMessageToolName => switch (stringArg(call.argumentsJson, "to")) {
    parentAddress => null,
    final to => to,
  },
  _ => null,
};

/// What one turn may hand to other conversations, and how it reaches them: the
/// port the `task`, `send_message`, `start_session` and `stop` tools speak to.
abstract interface class Delegation {
  /// Whether this conversation may start sub-sessions: a chat's turn outside
  /// an Omada room, never a sub-agent's or a sub-session's.
  bool get startsSessions;

  /// Whether another conversation started this one, so it has a parent to
  /// message.
  bool get hasParent;

  /// Start sub-agent [id] as `@`[agent] on [prompt], over a copy of this
  /// conversation where it [fork]s. What answers the call is the action's
  /// result: its answer, or the started-in-the-background fact where
  /// [background] or its handle's [TurnAction.background] leaves it running.
  Future<TurnAction> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  });

  /// Say [text] to [to], a sub-agent or sub-session this conversation started,
  /// or [parentAddress]; [callId] names the message in a sub-agent's transcript.
  Future<TurnAction> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  });

  /// Start a sub-session titled [title] on [prompt]. Answers the chat at once.
  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  });

  Future<ShellResult> stop(String id);

  /// Carry on sub-agent [id]'s answer to [callId], cut off when the app went; null
  /// where there is nothing to carry on.
  Future<ShellResult?> resume(String id, {required String callId});

  /// Stop the sub-agents this turn is waiting on; one in the background works on.
  Future<void> cancel();
}

/// What [ref]'s turn hands work to, for a turn in [project] whose conversation is
/// [conversation], summarized as far as [compactions] go; [parentChat] is the
/// chat that started [ref]'s chat as a sub-session, if one did. [participant]
/// is who answers the turn, which scopes a room's sub-agents to its member;
/// [omada] is whether the project runs as a team room.
typedef DelegationFactory =
    Delegation Function(
      ConversationRef ref, {
      required String? project,
      required List<Message> conversation,
      required List<ConversationCompaction> compactions,
      required String? parentChat,
      required String participant,
      required bool omada,
    });
