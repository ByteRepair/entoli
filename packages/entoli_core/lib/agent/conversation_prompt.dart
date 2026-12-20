import "../model/formatting.dart" show safeCut, safeTail;
import "../model/models.dart";

/// A prompt's view of the conversation and of the agent's latest work,
/// cleaned the way its reader needs: plain text by default, or a voice's
/// [speakable] where what is read aloud should say what code and paths are.
class ConversationPrompt {
  const ConversationPrompt({this.clean});

  /// How a message's text is made readable for this reader; null leaves it
  /// as it was written.
  final String Function(String)? clean;

  String _clean(String text) => clean?.call(text) ?? text;

  /// What came of the agent's work on [reply], the reply a turn ended on.
  String report(Message? reply) {
    if (reply == null || reply.role != MessageRole.assistant) {
      return "The work stopped without a result.";
    }
    if (reply.parts.lastOrNull case ErrorPart(:final message)) {
      return "The work failed: $message";
    }
    // The answer, not what it said between its tools.
    final said = _clean(reply.finalText).trim();
    return said.isEmpty
        ? "The work finished, with nothing to say of it."
        : "The work finished. Your written reply, which the user sees on "
              "screen:\n${safeCut(said, _maxReport)}";
  }

  /// The user's and the assistant's words in [soFar], one line each. Read
  /// from the end, so a long chat costs no more than its last words.
  String talk(List<Message> soFar) {
    var talk = "";
    for (final message in soFar.reversed) {
      if (talk.length >= _maxTalk) break;
      final who = switch (message.role) {
        MessageRole.user => "User",
        MessageRole.assistant => "Assistant",
        _ => null,
      };
      if (who == null) continue;
      final said = _clean(message.plainText).trim();
      if (said.isEmpty) continue;
      talk = talk.isEmpty ? "$who: $said" : "$who: $said\n$talk";
    }
    return safeTail(talk, _maxTalk);
  }
}

const _maxReport = 4000;
const _maxTalk = 4000;

/// The conversation so far, unfiltered, for a driver that does not speak.
String conversationSoFar(List<Message> soFar) =>
    const ConversationPrompt().talk(soFar);

/// What came of the agent's work on [reply], unfiltered.
String workReport(Message? reply) => const ConversationPrompt().report(reply);
