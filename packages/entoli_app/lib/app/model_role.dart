import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ImageModel;
import "package:entoli_core/model/l10n/translation.dart";

import "../core/l10n/translation.dart";

/// What a picker's model is for, which decides what it is offered.
enum ModelRole {
  /// Answers turns, which the agent does through tools: only models that call
  /// them, with a window that holds a turn.
  agent,

  /// A background completion — a memory pass — which needs only text in and
  /// text out, but a window that holds a turn.
  text,

  /// A chat's title or a command's verdict: any chat model, a small window
  /// included.
  shortAsk,

  /// Answers `image_generation`: only models that make images.
  image,

  /// Voice mode's ears through a provider: only models that transcribe.
  transcription,

  /// Voice mode's voice through a provider: only models that speak.
  speech,

  /// Voice mode held by one model: only those that take speech and answer
  /// in it.
  speechToSpeech,

  /// Dictation's ears: only models that transcribe as the words come.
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

  /// Whether its models are chat models: the ones only an endpoint's own list
  /// names are offered, being taken for chat models since nothing says
  /// otherwise, and whether one sees images is worth filtering on.
  bool get chat => this == agent || this == text || this == shortAsk;

  bool get voice =>
      this == transcription ||
      this == speech ||
      this == speechToSpeech ||
      this == dictation;

  /// What the picker's page is called.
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
