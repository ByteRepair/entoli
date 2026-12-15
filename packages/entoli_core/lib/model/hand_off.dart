import "caption.dart";
import "formatting.dart" show cutHead, cutTail;
import "live_voice.dart" show LiveSpeaker;

/// Work the model holding a live conversation passes to the agent: what it
/// asks for, and what was said since it last asked, for what the asking left
/// out. Both are bounded, the request keeping its start and the talk its end.
final class HandOff {
  HandOff(String request, Iterable<Caption> said)
    : request = cutHead(request, maxRequest),
      talk = _talkOf(said);

  static const maxRequest = 4 * 1024;
  static const maxTalk = 4 * 1024;

  final String request;
  final String talk;

  static String _talkOf(Iterable<Caption> said) => cutTail(
    [
      for (final caption in said)
        switch (caption.speaker) {
          LiveSpeaker.user => "User: ${caption.text}",
          LiveSpeaker.assistant => "Assistant: ${caption.text}",
        },
    ].join("\n"),
    maxTalk,
  );
}
