import "dart:typed_data";

import "package:flutter/foundation.dart"
    show ValueListenable, debugPrint, kDebugMode;

import "l10n/translation.dart";
import "voice_model.dart";

/// A voice-mode failure, or a decision that silently stops one from answering.
/// Not gated on [kDebugMode], since a release build is what a user reports
/// from, and never a transcript: a transcript is in `conv.jsonl` already, and
/// a second copy in a device log is speech nobody chose to put there. Assume
/// every line is pasted into an issue unread.
void voiceFailed(String what) => debugPrint("voice: $what");

/// What voice mode is doing, in debug builds only.
///
/// Taken as a closure so a release build does not build the string it is about
/// to throw away.
void voiceLog(String Function() action) {
  if (kDebugMode) debugPrint("voice: ${action()}");
}

typedef Transcribe = Future<String> Function(Uint8List wav);

/// A sentence as audio: WAV where the provider honours the request for it,
/// whatever it sent otherwise.
typedef Synthesize = Future<Uint8List> Function(String text);

sealed class Hearing {
  const Hearing();
}

class HearOnDevice extends Hearing {
  const HearOnDevice(this.model);
  final RecognitionModel model;
}

class HearThrough extends Hearing {
  const HearThrough(this.transcribe);
  final Transcribe transcribe;
}

sealed class Speaking {
  const Speaking();
}

class SpeakOnDevice extends Speaking {
  const SpeakOnDevice(this.model);
  final SpeechModel model;
}

class SpeakThrough extends Speaking {
  const SpeakThrough(this.synthesize);
  final Synthesize synthesize;
}

/// Listening and speaking, on whatever this platform can do it with: sherpa's
/// models on the desktops and Android, the system's engines on the Apples and
/// beside sherpa on Android.
///
/// A voice turn is an ordinary turn: this port hands text up and takes text
/// down, and `ui/voice/voice_controller.dart` puts either into a chat.
abstract class Voice {
  const Voice();

  /// Whether the settings page's missing-engine block can point at engine
  /// installs here: the block is Android's store engines alone, and on a
  /// platform without any it would be a lie. Asked of the platform rather than
  /// the probe, whose answer may say nothing for a phone.
  bool get hasEngineInstalls => false;

  /// Whether this platform has the downloadable catalog beside the device's own
  /// engines, and can run a provider's transcription model, which is also
  /// sherpa. Speaking through a provider needs only a player, and is
  /// everywhere.
  bool get hasModelCatalog => true;

  /// The engines this build can run a downloaded model with; a catalog row
  /// whose engine is missing is not offered. The system engines are not here:
  /// [systemEngines] answers for them.
  Future<Set<VoiceEngine>> engines() async => const {};

  /// The native picks this platform's engines stand for: a true answer from
  /// [systemEngines] puts these in the installed set, and a null setting
  /// defaults to them. Null where there are none: the desktops whose engines
  /// are all downloaded.
  ({String recognition, String speech})? get nativePicks => null;

  /// Which of the device's own engines are there. Asked once at startup, and
  /// its answer joins the installed models so a sentinel pick is consulted on
  /// the same terms as a downloaded one.
  Future<NativeVoiceEngines> systemEngines() async => NativeVoiceEngines.none;

  /// The languages the device's own engines can be asked for. A downloaded
  /// model is one language already, which is why [start]'s `language` reaches
  /// Android and nothing else.
  Future<List<VoiceLanguage>> systemLanguages() async => const [];

  /// Load the models and open the microphone. Throws if a model is not
  /// installed or will not load, which the caller shows rather than swallows.
  ///
  /// With no [hearing] no microphone is opened and the session only speaks;
  /// with no [speaking] it only listens and loads no speech model. It opens
  /// with the microphone shut, and something has to ask for it — opening a
  /// capture at the door and closing it again for the first turn is a real
  /// device start and stop. [language] is a BCP-47 tag the system engines are
  /// asked to hear and speak in, null being whatever the device is set to.
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  });
}

/// A language the device's own engines can be asked for: a BCP-47 [tag] and
/// the [name] the device calls it by, composed there since the platform knows
/// what the user reads Greek as.
class VoiceLanguage {
  const VoiceLanguage({required this.tag, required this.name});

  final String tag;
  final String name;
}

/// Which of the device's own engines are actually there, which is what the
/// Android-system sentinels resolve to. Asked of the platform rather than
/// inferred: `TextToSpeech` needs an engine, and a phone with no Google apps on
/// it may have none.
class NativeVoiceEngines {
  const NativeVoiceEngines({
    required this.recognition,
    required this.speech,
    this.answered = true,
  });

  final bool recognition;
  final bool speech;

  /// False where the platform was asked and the asking failed: it has neither
  /// for this launch.
  final bool answered;

  /// Nothing of the platform's own: not Android, or Android's channel said
  /// nothing.
  static const none = NativeVoiceEngines(recognition: false, speech: false);

  static const unanswered = NativeVoiceEngines(
    recognition: false,
    speech: false,
    answered: false,
  );
}

/// A microphone and its transcriber. Whoever starts one has to [dispose] it.
abstract class ListeningSession {
  Stream<VoiceEvent> get events;

  /// How loud the microphone is, 0 to 1, for the voiceprint to follow. A
  /// listenable because it changes every audio frame.
  ValueListenable<double> get level;

  /// Open or shut the microphone. Nothing to listen with makes it a no-op, and
  /// asking for what it is already doing is one too; shut has to mean the
  /// device is no longer recording, which the system's microphone indicator
  /// says either way.
  ///
  /// Shutting drops the utterance being said, which is right when it is no
  /// longer the user's turn; [finish] keeps that last utterance instead and a
  /// session with nothing to speak ends in [VoiceHeardOut]. One that streams
  /// drops nothing either way: the words are with the service already.
  Future<void> setListening(bool on, {bool finish = false});

  Future<void> dispose();
}

/// A [ListeningSession] with a service, which may be long in answering. It can
/// be disposed of meanwhile, letting the microphone go at once.
abstract class StreamingSession implements ListeningSession {
  /// Opens the microphone, shut, and the way to the service. Throws where
  /// something refused, having let go of it all, or where [dispose] came first.
  Future<void> open();
}

/// Speech on its way, as something to follow and steer: how far through it is,
/// holding it where it is, and the rate it is read at. Shared by the speaking
/// half and by [VoiceSession], which forwards its speaker's.
///
/// None of the engines here can jump within speech already made: audio is made
/// a sentence at a time and nothing says which word is being played. A jump is
/// the caller saying the rest again from a word, which is also what a rate
/// change and a pause come to where the engine cannot do it in place.
abstract class SpeechPlayback {
  /// How far through everything handed over since it started — or since the
  /// last stop — playback has got, 0 to 1.
  ValueListenable<double> get progress;

  /// Read speech at [rate], 1 being the engine's own. True where the rate
  /// reaches what is already playing; false where it only reaches what is
  /// said next, which leaves the caller to say the rest again.
  Future<bool> setRate(double rate);

  /// Whether [pause] holds what is playing and [resume] carries on. False
  /// where the engine has no pause, and the caller says the rest again from
  /// the word it stopped at instead.
  bool get canPause;

  Future<void> pause();

  Future<void> resume();
}

/// A session, one at a time, holding a worker isolate.
abstract class VoiceSession implements ListeningSession, SpeechPlayback {
  /// Say [text], after anything already queued. Sentence-sized chunks let the
  /// first be read while the rest of the reply is still being written.
  Future<void> speak(String text);

  /// Drop what is queued and stop what is playing. What the user talking over
  /// the reply amounts to, and what leaving the screen does.
  Future<void> stopSpeaking();
}

sealed class VoiceEvent {
  const VoiceEvent();

  factory VoiceEvent.settled(String text) =>
      text.trim().isEmpty ? const VoiceHearing("") : VoiceHeard(text.trim());
}

/// The utterance being said, as far as it has been heard. Each replaces the one
/// before, and only from what transcribes as it listens.
class VoiceHearing extends VoiceEvent {
  const VoiceHearing(this.text);

  final String text;
}

/// An utterance, transcribed. Empty transcriptions never reach here — a cough
/// is a speech segment to a VAD and nothing to a conversation.
class VoiceHeard extends VoiceEvent {
  const VoiceHeard(this.text);

  final String text;
}

/// Every utterance said before a `finish` has been handed over. Not promised,
/// since a service may never answer.
class VoiceHeardOut extends VoiceEvent {
  const VoiceHeardOut();
}

class VoiceFellSilent extends VoiceEvent {
  const VoiceFellSilent();
}

/// Something went wrong mid-session — the microphone was taken, a model
/// threw. The session stays alive.
class VoiceFailed extends VoiceEvent {
  const VoiceFailed(this.message);

  final Phrase message;
}
