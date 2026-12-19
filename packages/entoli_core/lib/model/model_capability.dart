import "live_voice.dart";
import "model_info.dart";
import "voice.dart";

/// A model as a setting names it: the provider it is reached through and its id
/// there. Both halves, always — two providers can serve the same id.
typedef ModelRef = ({String providerId, String modelId});

/// One thing one model can do, served by one provider. What it can do is its
/// type: a model that both chats and draws is two of these sharing a [ref], and
/// "can it speak" is "is there a [SynthesisModel] for it".
///
/// Running it is not the provider's business. A hosted model runs over its
/// provider's client and an on-device one on whatever this platform brought —
/// sherpa, the system's engines, the llama pool — which each implementation
/// holds rather than the provider.
abstract class Model {
  ModelRef get ref;

  /// What is known of it: models.dev's entry, one added by hand, or what the
  /// app says of its own on-device models.
  ModelInfo get info;
}

/// Answers turns and background completions. Run through the provider's
/// client, which the registry keys by [Model.ref]'s provider.
abstract interface class ChatModel implements Model {
  /// A live conversation it holds, hearing and speaking through the session
  /// [voice] opens.
  LiveSession converse(Future<VoiceSession> Function() voice);
}

/// Hears speech, for voice mode.
abstract interface class TranscriptionModel implements Model {
  /// [context] is read before each utterance for what is written ahead of it,
  /// where the model takes any.
  Hearing hearing({String? Function()? context});

  /// The device's own engine, which is asked for a language rather than
  /// being one.
  bool get systemEngine;
}

/// Writes speech down as it is being said, for dictation.
abstract interface class StreamingTranscriptionModel implements Model {
  /// A session through [devices], not yet open. [context] is what is written
  /// before the speech, where the service takes any.
  StreamingSession listen(LiveDevices devices, {String? context});
}

/// Speaks text, for voice mode and reading a reply out. [voice] is a hosted
/// provider's name for one; an on-device model's speaker is picked apart.
abstract interface class SynthesisModel implements Model {
  Speaking speaking({String? voice});

  /// See [TranscriptionModel.systemEngine]. Its voice is the user's, set in
  /// the OS.
  bool get systemEngine;

  /// Whether a voice is picked by the provider's name for one.
  bool get namesVoices;

  /// Those names, where the provider lists them: the first is the voice used
  /// with none picked.
  List<String> get voices;

  /// How many voices it has to pick between by number, none where a voice is
  /// named or the OS picks it.
  int get speakers;
}

/// Speech in, speech out: holds a live conversation by itself.
abstract interface class SpeechToSpeechModel implements Model {
  /// The conversation it holds through [devices], which nothing has been
  /// asked of yet. [voice] is the provider's name for one; null takes its
  /// default.
  LiveSession converse(LiveDevices devices, {String? voice});

  /// See [SynthesisModel.voices].
  List<String> get voices;

  /// The speech model with the same voices, which reads a sample of one: this
  /// model speaks only in a call. Null where its provider has none.
  ModelRef? get sampler;
}

/// Watches a live video feed of the desktop, for Cephalon. It says only how
/// it is reached: the driver that holds the call is `entoli_cephalon`'s.
abstract interface class DesktopVideoModel implements Model {
  LiveVideoLink link(LiveDevices devices);
}

/// Where a watching model is reached, and with what.
class LiveVideoLink {
  const LiveVideoLink({
    required this.model,
    required this.endpoint,
    required this.devices,
  });

  final String model;
  final Uri endpoint;
  final LiveDevices devices;
}

/// The voice a model is asked for: [picked] where it is one of [voices], else
/// the first of them, a pick made for another provider's model being nobody
/// here. As picked where none are listed.
String? voiceAmong(List<String> voices, String? picked) =>
    voices.isEmpty || voices.contains(picked) ? picked : voices.first;

/// The same for a model whose voices are numbered: [picked] where it has that
/// many, else the first.
int speakerAmong(int speakers, int picked) => picked < speakers ? picked : 0;
