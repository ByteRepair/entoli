import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ImageModel;
import "package:entoli_core/model/l10n/translation.dart";

import "../core/l10n/translation.dart";

enum ModelRole {
  /// Answers turns, which the agent does through tools.
  agent,

  /// A background completion — a memory pass.
  text,

  /// A chat's title or a command's verdict.
  shortAsk,

  /// Answers `image_generation`.
  image,

  /// Voice mode's ears through a provider.
  transcription,

  /// Voice mode's voice through a provider.
  speech,

  /// Voice mode held by one model.
  speechToSpeech,

  /// Dictation's ears.
  dictation;

  bool offers(Model m) => switch (this) {
    agent => m is ChatModel && m.info.answersTurns && m.info.holdsTurns,
    text => m is ChatModel && m.info.holdsTurns,
    shortAsk => m is ChatModel,
    image => m is ImageModel,
    transcription => m is TranscriptionModel,
    speech => m is SynthesisModel,
    speechToSpeech => m is SpeechToSpeechModel,
    dictation => m is StreamingTranscriptionModel,
  };

  /// Whether its models are chat models, so whether one sees images is worth
  /// filtering on.
  bool get chat => this == agent || this == text || this == shortAsk;

  bool get voice =>
      this == transcription ||
      this == speech ||
      this == speechToSpeech ||
      this == dictation;

  String title(Translations tr) => switch (this) {
    image => tr.models.chooseAnImageModel,
    transcription => tr.models.chooseATranscriptionModel,
    speech => tr.models.chooseASpeechModel,
    speechToSpeech => tr.models.chooseASpeechToSpeechModel,
    _ => tr.models.chooseAModel,
  };

  /// What a picker with no models at all says, for a role that is most often
  /// a provider without such models rather than a model missing from a list.
  ({String title, String note})? empty(Translations tr) => switch (this) {
    image => (
      title: tr.models.noImageModels,
      note: tr.models.noneOfYourProvidersMakes,
    ),
    transcription => (
      title: tr.models.noTranscriptionModels,
      note: tr.models.nothingHereCanListenYet,
    ),
    speech => (
      title: tr.models.noSpeechModels,
      note: tr.models.nothingHereCanSpeakYet,
    ),
    speechToSpeech => (
      title: tr.models.noSpeechToSpeechModels,
      note: tr.models.noneOfYourProvidersConverses,
    ),
    _ => null,
  };
}
