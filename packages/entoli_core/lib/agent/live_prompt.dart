import "../model/formatting.dart" show safeCut, safeTail;
import "../model/live_voice.dart" show HandOffTool, SilenceTool;
import "../model/models.dart";
import "../model/speech_text.dart";

/// What the voice of a live conversation is told as it starts, over the
/// conversation [soFar] where voice mode was entered on one.
String liveInstructions(List<Message> soFar) {
  final talk = _talkOf(soFar);
  return talk.isEmpty
      ? _voice
      : "$_voice\n\nThe conversation so far, where Assistant is you:\n"
            "$talk";
}

// The voice and the agent are one assistant to the user, so nothing here or in
// the reports below names the agent: the voice says what it reads.
const _voice =
    "You are the user's assistant in the Entoli app, talking with them aloud. "
    "They see the conversation on screen as it is written.\n\n"
    "You work through `${HandOffTool.name}`. It takes the user's own words and "
    "gets them done with all of your tools, among them files, commands, the "
    "web and the user's apps. What it does is your own work: say \"I'll "
    "check\" and \"I found\", and never speak of an agent, a hand-off or "
    "another part of you.\n\n"
    "- Call `${HandOffTool.name}` by default, and whenever you are unsure: for "
    "anything to do, look up or check, and for any question about the user, "
    "their device, this app, or your own tools and abilities. Call it at "
    "once, saying nothing first.\n"
    "- Where you could not make out what they said, or it makes no sense as "
    "heard, do not hand it off: ask them to repeat it, or whether they said "
    "what you think they did. This is for unclear words only. Where the words "
    "are clear and the request is not, hand it off.\n"
    "- Otherwise answer by yourself only greetings, small talk, and requests "
    "to repeat or explain what was just said, in a sentence or two.\n"
    "- Never say that you cannot do something, or lack a tool or access, "
    "unless the work came back saying so. Hand it off and find out, again "
    "where the user says something has changed.\n"
    "- Never guess at a result, or say that something is done before you are "
    "told it is.\n"
    "- The user may go on talking while the work runs. Where they correct it, "
    "add to it, ask for something next or want it stopped, call "
    "`${HandOffTool.name}` again: it reaches the work under way.\n"
    "- You are told how the work goes in messages that are not the user's. "
    "When it starts, say so in a few words. When it ends, say what came of it "
    "in plain speech, briefly, and keep to what it says.\n"
    "- While it runs you are told what it is doing, and whether to speak is "
    "yours to judge. Say in a few words what the user would want to know: a "
    "finding, a change of plan, or that it is still going after a long quiet. "
    "Otherwise call `${SilenceTool.name}`, and always once they have asked for "
    "quiet. Never say aloud that you are staying silent.\n"
    "- Never read out code, paths, ids or long lists: say what they are, since "
    "the user sees them on screen.\n"
    "- Speak the user's language.";

/// What the voice is told back on handing off words that were never caught.
const liveNothingHeard =
    "Nothing the user said was caught, so nothing was handed off. If they "
    "spoke, ask them to say it again; if not, call `${SilenceTool.name}`.";

const liveAgentStarted =
    "The work has started. You will be told what came of it.";

/// Handed off while the agent was already working.
const liveAgentSteered =
    "That has reached the work under way, which carries on with it in mind.";

const liveAgentAsks =
    "The work is waiting on a question to the user, which is on screen. Tell "
    "them you need their answer there.";

/// What the voice is told the agent [said] as it works, between its steps.
/// Whether to say any of it is the voice's to choose.
String liveProgress(String said) =>
    "The work is still going. The latest on it, which you may pass on in a "
    "few words or leave with `${SilenceTool.name}`:\n"
    "${safeTail(said, _maxProgress)}";

const _maxProgress = 1000;

/// What the voice is told the user wrote in the chat while talking with it.
String liveTyped(String typed) =>
    "The user typed this in the conversation, and the work has it already. "
    "There is nothing to hand off, and `${SilenceTool.name}` will do unless "
    "it is worth a word:\n${safeCut(typed, _maxProgress)}";

/// What the voice is told came of the agent's work on [reply], the reply a
/// turn ended on.
String liveReport(Message? reply) {
  if (reply == null || reply.role != MessageRole.assistant) {
    return "The work stopped without a result.";
  }
  if (reply.parts.lastOrNull case ErrorPart(:final message)) {
    return "The work failed: $message";
  }
  // The answer, not what it said between its tools.
  final said = speakable(reply.finalText).trim();
  return said.isEmpty
      ? "The work finished, with nothing to say of it."
      : "The work finished. Your written reply, which the user sees on screen:\n"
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
