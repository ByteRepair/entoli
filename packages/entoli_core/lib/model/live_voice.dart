import "package:flutter/foundation.dart" show ValueListenable;

/// Two-way audio with a service that hears and speaks, where this platform
/// can hold one. Each [call] is one conversation's.
abstract interface class LiveVoice {
  LiveCall call();
}

/// The device's half of a live conversation: the microphone going out, the
/// service's voice coming in, and a channel of text beside them. It takes what
/// it plays out of what it hears, so the microphone can stay open under a
/// reply.
abstract interface class LiveCall {
  /// Opens the microphone, shut, and the speaker, and answers what this end
  /// offers the service, with a text channel named [channel].
  Future<String> offer(String channel);

  /// What the service answered the offer with. Completes once the text
  /// channel is open.
  Future<void> accept(String answer);

  /// What the service says on the text channel. Done when the call ends.
  Stream<String> get messages;

  void send(String message);

  /// How loud the microphone is, 0 to 1.
  ValueListenable<double> get level;

  void setMicrophone(bool on);

  Future<void> close();
}

/// A voice that holds a conversation by itself: it hears the user, answers
/// aloud what it can, and hands on what is work for the agent. One model that
/// does it all, or several put together; nothing above knows which.
abstract interface class LiveSession {
  /// Opens the devices, the microphone shut, and starts the conversation
  /// under [instructions]. Throws where something refused; [close] is the
  /// caller's either way.
  Future<void> open(String instructions);

  /// Done after the one [LiveEnded], where it ends by itself.
  Stream<LiveEvent> get events;

  /// How loud the microphone is, 0 to 1. Null where that is not known.
  ValueListenable<double>? get level;

  /// Whether the microphone may stay open while the voice speaks, the echo of
  /// it taken out before it is heard. Where it may not, an open microphone
  /// would have the voice answering itself.
  bool get canBeSpokenOver;

  /// [finish] where the user shut it having finished talking, so what was
  /// being said is still answered.
  void setMicrophone(bool on, {bool finish = false});

  /// Tells the voice what came of the agent's work, which it then says.
  /// [handOff] is the [HandedOff] this answers, null for work it did not ask
  /// for. With [aloud] false it is only told.
  void report(String result, {String? handOff, bool aloud = true});

  /// Stops what the voice is saying, the conversation going on.
  void hush();

  Future<void> close();
}

/// What a [LiveSession] reports.
sealed class LiveEvent {
  const LiveEvent();
}

/// The user started talking.
final class UserSpeaking extends LiveEvent {
  const UserSpeaking();
}

/// The voice started talking, or stopped.
final class VoiceSpeaking extends LiveEvent {
  const VoiceSpeaking(this.speaking);
  final bool speaking;
}

/// The voice answered what the user said by itself.
final class Answered extends LiveEvent {
  const Answered({required this.heard, required this.said});

  /// The user's words, as heard.
  final String heard;
  final String said;
}

/// The voice takes what the user said for the agent's work. [id] is what
/// [LiveSession.report] answers it by.
final class HandedOff extends LiveEvent {
  const HandedOff(this.id, {required this.heard});
  final String id;

  /// The user's words, as heard.
  final String heard;
}

/// The conversation is over, with [error] where it did not end by being
/// closed.
final class LiveEnded extends LiveEvent {
  const LiveEnded([this.error]);
  final String? error;
}

/// The one tool every [LiveSession] gives its model: what the user asked for
/// is the agent's to do. It takes nothing, since the agent is given the
/// user's own words.
abstract final class HandOffTool {
  static const name = "hand_off";
  static const description =
      "Pass what the user just asked for to the agent, which can read and "
      "change files, run commands, search the web and use the user's tools. "
      "The agent receives the user's own words. Call it for anything that "
      "needs doing or looking up, and whenever the user speaks to the work "
      "under way.";
  static const schema = <String, dynamic>{
    "type": "object",
    "properties": <String, dynamic>{},
  };
}
