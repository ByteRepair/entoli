import "../model/formatting.dart" show safeCut, safeTail;
import "../model/live_voice.dart" show HandOffTool;
import "../model/models.dart";
import "../model/speech_text.dart";

/// What the voice of a live conversation is told as it starts, over the
/// conversation [soFar] where voice mode was entered on one.
String liveInstructions(List<Message> soFar) {
  final talk = _talkOf(soFar);
  return talk.isEmpty
      ? _voice
      : "$_voice\n\nThe conversation so far, which the agent has in full:\n"
            "$talk";
}

const _voice =
    "You are the voice of an assistant in the Entoli app. The user is talking "
    "with you aloud, and sees the conversation on screen as it is written.\n\n"
    "You speak and the agent works. The agent can read and change files, run "
    "commands, search the web and use the user's tools; you can do none of "
    "that, and you never guess at what it would find.\n\n"
    "- Answer greetings, small talk and questions about what was just said "
    "yourself, in a sentence or two.\n"
    "- For anything to do, look up or check, call `${HandOffTool.name}` at once, saying "
    "nothing first. When it answers, tell the user in a few words that the "
    "agent is on it.\n"
    "- The user may go on talking while the agent works. Where they speak to "
    "the work, to correct it, add to it or stop it, call `${HandOffTool.name}` again so "
    "the agent hears it.\n"
    "- When you are told what came of the work, say it in plain speech, "
    "briefly. Never read out code, paths, ids or long lists: say what they "
    "are, since the user sees them on screen.\n"
    "- Speak the user's language.";

/// What the voice is told back on handing off words that were never caught.
const liveNothingHeard =
    "Nothing the user said was caught. Ask them to say it again.";

const liveAgentStarted =
    "The agent has started on it. You will be told what came of it.";

/// Handed off while the agent was already working.
const liveAgentSteered =
    "The agent has been told, and is carrying on with it in mind.";

const liveAgentAsks =
    "The agent has stopped to ask the user a question, which is on screen. "
    "Tell them it needs their answer there.";

/// What the voice is told came of the agent's work on [reply], the reply a
/// turn ended on.
String liveReport(Message? reply) {
  if (reply == null || reply.role != MessageRole.assistant) {
    return "The agent stopped without a reply.";
  }
  if (reply.parts.lastOrNull case ErrorPart(:final message)) {
    return "The agent's work failed: $message";
  }
  // The answer, not what it said between its tools.
  final said = speakable(reply.finalText).trim();
  return said.isEmpty
      ? "The agent finished and wrote nothing to say."
      : "The agent finished. Its reply, which the user sees on screen:\n"
            "${safeCut(said, _maxReport)}";
}

const _maxReport = 4000;
const _maxTalk = 4000;

/// Read from the end, so a long chat costs no more than its last words.
String _talkOf(List<Message> soFar) {
  var talk = "";
  for (final message in soFar.reversed) {
    if (talk.length >= _maxTalk) break;
    final who = switch (message.role) {
      MessageRole.user => "User",
      MessageRole.assistant => "Assistant",
      _ => null,
    };
    if (who == null) continue;
    final said = speakable(message.plainText).trim();
    if (said.isEmpty) continue;
    talk = talk.isEmpty ? "$who: $said" : "$who: $said\n$talk";
  }
  return safeTail(talk, _maxTalk);
}
