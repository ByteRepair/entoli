import "l10n/translation.dart";

/// How hard the image model works on one image, named as OpenAI's `quality` is;
/// [auto] sends nothing and leaves the provider's own default.
enum ImageQuality { auto, low, medium, high }

final imageQualityLabels = <ImageQuality, Phrase>{
  ImageQuality.auto: Phrase((tr) => tr.common.defaultLabel),
  ImageQuality.low: Phrase((tr) => tr.model.low),
  ImageQuality.medium: Phrase((tr) => tr.model.medium),
  ImageQuality.high: Phrase((tr) => tr.model.high),
};

/// How long a reasoning model thinks before it answers, sent as the OpenAI
/// shape's `reasoning_effort` and mapped onto a thinking budget for Anthropic;
/// [auto] sends nothing.
enum ReasoningEffort {
  auto,
  low,
  medium,
  high;

  String? get wire => this == auto ? null : name;
}

final reasoningEffortLabels = <ReasoningEffort, Phrase>{
  ReasoningEffort.auto: Phrase((tr) => tr.common.defaultLabel),
  ReasoningEffort.low: Phrase((tr) => tr.model.low),
  ReasoningEffort.medium: Phrase((tr) => tr.model.medium),
  ReasoningEffort.high: Phrase((tr) => tr.model.high),
};
