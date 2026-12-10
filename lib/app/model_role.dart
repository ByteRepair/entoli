import "package:entoli_core/model/local_model.dart" show isShortAskModel;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ImageModel;
import "package:entoli_core/model/l10n/translation.dart";

import "../core/l10n/phrases.dart";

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
    image => tr(ModelsPhrase.chooseAnImageModel),
    transcription => tr(ModelsPhrase.chooseATranscriptionModel),
    speech => tr(ModelsPhrase.chooseASpeechModel),
    _ => tr(ModelsPhrase.chooseAModel),
  };

  /// What a picker with no models at all says, for a role that is most often
  /// a provider without such models rather than a model missing from a list.
  ({String title, String note})? empty(Translation tr) => switch (this) {
    image => (
      title: tr(ModelsPhrase.noImageModels),
      note: tr(ModelsPhrase.noneOfYourProvidersMakes),
    ),
    transcription => (
      title: tr(ModelsPhrase.noTranscriptionModels),
      note: tr(ModelsPhrase.nothingHereCanListenYet),
    ),
    speech => (
      title: tr(ModelsPhrase.noSpeechModels),
      note: tr(ModelsPhrase.nothingHereCanSpeakYet),
    ),
    _ => null,
  };
}
