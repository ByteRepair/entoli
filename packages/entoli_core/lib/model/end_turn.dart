import "models.dart";
import "reaction.dart" show Reactions;

/// The tool a room member calls to say nothing; controller, projection and page
/// all read a reply by its name.
const endTurnToolName = "end_turn";

/// Whether [message] ended with `end_turn` and said nothing, so it stays on the
/// log but off the page.
bool endedSilently(Message message) =>
    message.role == MessageRole.assistant &&
    !message.hasText &&
    message.parts.any(
      (p) => p is ToolCallPart && p.toolCall.name == endTurnToolName,
    );

/// Whether [message] is a row on the page; a say taken back before its turn
/// was never said.
bool drawnAsRow(Message message) =>
    !endedSilently(message) &&
    message.reaction == null &&
    message.retraction != Retraction.beforeItsTurn;
