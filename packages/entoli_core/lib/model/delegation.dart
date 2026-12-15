import "agent_backend.dart" show sendMessageToolName, taskToolName;
import "conversation_ref.dart";
import "models.dart" show ChatState, ConversationCompaction, Message, ToolCall;
import "shell.dart" show ShellResult;
import "tool_arg.dart";

/// The name a sub-agent sends to, to reach whoever started it.
const parentAddress = "parent";

/// Who [call] waits on: the sub-agent a `task` starts, or whom a
/// `send_message` is said to. Null where it waits on nobody — a word to the
/// parent answers at once, as does any other tool.
String? waitsOn(ToolCall call) => switch (call.name) {
  taskToolName => call.id,
  sendMessageToolName => switch (stringArg(call.argumentsJson, "to")) {
    parentAddress => null,
    final to => to,
  },
  _ => null,
};

/// What one turn may hand to other conversations, and how it reaches them:
/// the port the `task`, `send_message`, `start_session` and `stop` tools
/// speak to.
/// A sub-agent and a sub-session are each a conversation of their own — a
/// sub-agent's a transcript inside this chat, a sub-session's a chat of the
/// user's — run by the same room a chat runs in, so what is said to one
/// while it works steers it, and what it answers where nobody waits reaches
/// this conversation's inbox. The app binds it per turn.
abstract interface class Delegation {
  /// Whether this conversation may start sub-sessions: a chat's turn, never
  /// a sub-agent's or a sub-session's.
  bool get startsSessions;

  /// Whether another conversation started this one, a sub-agent or a
  /// sub-session, so it has a parent to message.
  bool get hasParent;

  /// Start sub-agent [id] as `@`[agent] on [prompt], over a copy of this
  /// conversation where it [fork]s. Answers with its answer, or at once in
  /// the [background], its answer reaching this conversation's inbox.
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  });

  /// Say [text] to [to]: a sub-agent or sub-session this conversation
  /// started, or [parentAddress]. One at work is steered by it and an idle
  /// one answers it, [callId] naming the message in a sub-agent's
  /// transcript; the parent hears it as a report.
  Future<ShellResult> message(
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

  /// Stop sub-agent or sub-session [id], one this conversation started, where
  /// it is at work.
  Future<ShellResult> stop(String id);

  /// Carry on sub-agent [id]'s answer to [callId], cut off when the app
  /// went: null where there is nothing of it to carry on.
  Future<ShellResult?> resume(String id, {required String callId});

  /// Stop the sub-agents this turn is waiting on. One in the background
  /// works on: it is the conversation's, not the turn's.
  Future<void> cancel();
}

/// What [ref]'s turn hands work to, for a turn in [project] whose
/// conversation, up to and including what it was asked, is [conversation],
/// summarized as far as [compactions] go: what a fork copies. [parentChat]
/// is the chat that started [ref]'s chat as a sub-session, if one did.
typedef DelegationFactory =
    Delegation Function(
      ConversationRef ref, {
      required String? project,
      required List<Message> conversation,
      required List<ConversationCompaction> compactions,
      required String? parentChat,
    });
