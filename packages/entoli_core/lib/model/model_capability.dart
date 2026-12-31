import "live_voice.dart";
import "model_info.dart";
import "voice.dart";
import "voice_model.dart" show VoiceLanguageChoice;

/// A model as a setting names it: the provider it is reached through and its id
/// there, both halves always since two providers can serve the same id.
typedef ModelRef = ({String providerId, String modelId});

/// One thing one model can do, served by one provider: a model that both chats
/// and draws is two of these sharing a [ref]. Running it is not the provider's
/// business, since each implementation holds its own runtime.
abstract class Model {
  ModelRef get ref;

  /// What is known of it: models.dev's entry, one added by hand, or what the
  /// app says of its on-device models.
  ModelInfo get info;
}

/// Answers turns and background completions, through the provider's client.
abstract interface class ChatModel implements Model {
  /// A live conversation it holds, hearing and speaking through the session
  /// [voice] opens.
  LiveSession converse(Future<VoiceSession> Function() voice);
}

abstract interface class TranscriptionModel implements Model {
  /// [context] is read before each utterance for what is written ahead of it,
  /// where the model takes any.
  Hearing hearing({String? Function()? context});

  /// Which languages the voice language setting offers for this model.
  VoiceLanguageChoice get voiceLanguages;
}

abstract interface class StreamingTranscriptionModel implements Model {
  /// A session through [devices], not yet open. [context] is what is written
  /// before the speech, where the service takes any.
  StreamingSession listen(LiveDevices devices, {String? context});
}

/// Speaks text, for voice mode and reading a reply out: [voice] is a hosted
/// provider's name for one, where an on-device model's speaker is picked apart.
abstract interface class SynthesisModel implements Model {
  Speaking speaking({String? voice});

  /// See [TranscriptionModel.voiceLanguages].
  VoiceLanguageChoice get voiceLanguages;

  /// Whether a voice is picked by the provider's name for one.
  bool get namesVoices;

  /// Those names, where the provider lists them: the first is the voice used
  /// with none picked.
  List<String> get voices;

  /// How many voices it has to pick between, none where there is nothing to
  /// pick: the OS takes the voice, or the provider names it in [voices].
  int get speakers;

  /// What each of [speakers] is called, in order; empty where the model gives
  /// them no names.
  List<String> get speakerNames;
}

/// Speech in, speech out: holds a live conversation by itself.
abstract interface class SpeechToSpeechModel implements Model {
  /// The conversation it holds through [devices], not yet asked anything;
  /// [voice] is the provider's name for one, null taking its default.
  LiveSession converse(LiveDevices devices, {String? voice});

  /// See [SynthesisModel.voices].
  List<String> get voices;

  /// The speech model with the same voices that reads a sample of one: this one
  /// speaks only in a call. Null where its provider has none.
  ModelRef? get sampler;
}

/// The voice a model is asked for: [picked] where it is one of [voices], else
/// the first of them, a pick made for another provider's model being nobody
/// here; as picked where none are listed.
String? voiceAmong(List<String> voices, String? picked) =>
    voices.isEmpty || voices.contains(picked) ? picked : voices.first;

/// The same for a model whose voices are numbered: [picked] where it has that
/// many, else the first.
int speakerAmong(int speakers, int picked) => picked < speakers ? picked : 0;
