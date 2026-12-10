import "package:entoli_core/model/local_model.dart" show isShortAskModel;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ImageModel;
import "package:entoli_core/model/l10n/translation.dart";

/// What a picker's model is for, which decides what it is offered.
enum ModelRole {
  /// Answers turns, which the agent does through tools: only models that call
  /// them.
  agent,

  /// A background completion — a classifier verdict, a memory pass — which
  /// needs only text in and text out.
  text,

  /// A chat's title or a command's verdict: [text], plus the models that
  /// answer nothing longer ([isShortAskModel]).
  shortAsk,

  /// Answers `image_generation`: only models that make images.
  image,

  /// Voice mode's ears through a provider: only models that transcribe.
  transcription,

  /// Voice mode's voice through a provider: only models that speak.
  speech;

  bool offers(Model m) => switch (this) {
    agent => m is ChatModel && m.info.answersTurns,
    text || shortAsk => m is ChatModel,
    image => m is ImageModel,
    transcription => m is TranscriptionModel,
    speech => m is SynthesisModel,
  };

  /// Whether its models are chat models: the ones only an endpoint's own list
  /// names are offered, being taken for chat models since nothing says
  /// otherwise, and whether one sees images is worth filtering on.
  bool get chat => this == agent || this == text || this == shortAsk;

  bool get voice => this == transcription || this == speech;

  /// What the picker's page is called.
  String title(Translation tr) => switch (this) {
    image => tr("Choose an image model"),
    transcription => tr("Choose a transcription model"),
    speech => tr("Choose a speech model"),
    _ => tr("Choose a model"),
  };

  /// What the picker says with no models of this kind to list.
  String none(Translation tr) => switch (this) {
    image => tr("No image models"),
    transcription => tr("No transcription models"),
    speech => tr("No speech models"),
    _ => tr("No models"),
  };

  /// What a picker with no models at all says, for a role that is most often
  /// a provider without such models rather than a model missing from a list.
  String? emptyNote(Translation tr) => switch (this) {
    image => tr(
      "None of your providers makes images. OpenAI, Google and OpenRouter do: add "
      "one in Settings > Providers.",
    ),
    transcription => tr(
      "Nothing here can listen yet. Download a model in Settings > "
      "On-device, or add a provider with one: Groq has Whisper, and "
      "OpenAI's whisper-1 can be added by hand.",
    ),
    speech => tr(
      "Nothing here can speak yet. Download a model in Settings > "
      "On-device, or add a provider with one: Groq and Google have them, "
      "and OpenAI's tts-1 can be added by hand.",
    ),
    _ => null,
  };
}
