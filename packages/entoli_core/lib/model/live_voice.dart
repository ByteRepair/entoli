import "package:flutter/foundation.dart" show ValueListenable;

import "caption.dart" show LiveSpeaker;

/// Places live calls: the microphone and the speaker joined to a service that
/// holds the conversation itself. One call at a time, since the device has one
/// microphone.
abstract interface class LiveVoice {
  /// A call nothing has been asked of yet, its microphone off.
  LiveCall call();
}

/// Audio both ways and a channel of JSON messages beside it. It knows nothing
/// of what the messages mean.
abstract interface class LiveCall {
  /// Opens the devices and answers this side's SDP, its message channel named
  /// [channel]. Throws where the microphone was refused.
  Future<String> offer(String channel);

  /// Takes the far side's SDP. Done once [send] reaches it; throws where the
  /// two could not be joined.
  Future<void> accept(String answer);

  /// What the far side sends. Buffered until listened to, and done when the
  /// call is over, whoever ended it.
  Stream<String> get messages;

  /// Dropped once the call is over.
  void send(String message);

  /// How loud each side is, 0 to 1.
  ValueListenable<double> get microphoneLevel;
  ValueListenable<double> get speakerLevel;

  /// Off sends silence, and nothing heard while it was off is sent later.
  void setMicrophone(bool on);

  /// Off drops at once whatever was still to be played.
  void setSpeaker(bool on);

  Future<void> close();
}

/// Whatever plays the voice's part in a live conversation, device and all: one
/// model that hears and answers by itself, or several put together. It is read
/// as [LiveEvent]s and driven by what can be asked of it, and nothing above
/// knows which it is.
abstract interface class LiveSession {
  /// Opens the devices, the microphone shut, and starts the conversation with
  /// [instructions]. They name the two tools every session gives its model,
  /// `hand_off` and `stay_silent`. Throws where something refused; [close] is
  /// the caller's either way, and may come before this is done.
  Future<void> open(String instructions);

  /// Done after the one [LiveEnded], where it ends by itself.
  Stream<LiveEvent> get events;

  /// Whether the microphone can stay open while a reply plays, the echo of it
  /// cancelled before it is heard. Where it cannot, a microphone left open
  /// would have the voice answering itself. False until [open] is done.
  bool get canBeSpokenOver;

  /// How loud each side is, 0 to 1. Null where that is not known.
  ValueListenable<double>? get microphoneLevel;
  ValueListenable<double>? get speakerLevel;

  /// [finish] keeps what was being said as it shut, which otherwise may be
  /// dropped.
  void setMicrophone(bool on, {bool finish = false});

  /// Adds [context] to what the model knows, without asking it to speak.
  void tell(String context);

  /// Answers the hand-off [id], without asking it to speak.
  void completeHandOff(String id, String result);

  /// Asks the model to speak on what it was last told. Waits for the user to
  /// finish and for a reply under way; asks made meanwhile are one.
  void askReply();

  /// Takes back an ask still waiting.
  void withdrawAsk();

  /// Cuts the reply, at once and for good. The model is left knowing it was.
  void cutReply();

  Future<void> close();
}

sealed class LiveEvent {
  const LiveEvent();
}

/// The user started speaking, in what will be caption [captionId]. A reply
/// being played is cut by it.
final class UserSpoke extends LiveEvent {
  const UserSpoke(this.captionId);
  final String captionId;
}

/// What [speaker] has said so far in caption [id], the whole of it once
/// [finished].
final class CaptionHeard extends LiveEvent {
  const CaptionHeard(this.id, this.speaker, this.text, {this.finished = false});

  final String id;
  final LiveSpeaker speaker;
  final String text;
  final bool finished;
}

/// The model wants [request] done. Open until [LiveSession.completeHandOff].
final class HandOffAsked extends LiveEvent {
  const HandOffAsked(this.id, this.request);
  final String id;
  final String request;
}

/// A reply started to be heard.
final class ReplyStarted extends LiveEvent {
  const ReplyStarted();
}

/// A reply was played to its end, or cut.
final class ReplyEnded extends LiveEvent {
  const ReplyEnded();
}

/// The provider could not make a reply: [error] is its word for why. The
/// session goes on.
final class ReplyFailed extends LiveEvent {
  const ReplyFailed(this.error);
  final String error;
}

/// The session is over: [error] says why, and is null where the call just
/// closed.
final class LiveEnded extends LiveEvent {
  const LiveEnded([this.error]);
  final String? error;
}
