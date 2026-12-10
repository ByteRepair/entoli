import "l10n/translation.dart";

/// How hard the image model works on one image. Named as OpenAI's `quality`
/// is; [auto] sends nothing and leaves the provider's own default.
enum ImageQuality { auto, low, medium, high }

/// What each [ImageQuality] is called on a slider.
final imageQualityLabels = <ImageQuality, Phrase>{
  ImageQuality.auto: Phrase((tr) => tr.common.defaultLabel),
  ImageQuality.low: Phrase((tr) => tr.model.low),
  ImageQuality.medium: Phrase((tr) => tr.model.medium),
  ImageQuality.high: Phrase((tr) => tr.model.high),
};

/// How long a reasoning model thinks before it answers, sent as the OpenAI
/// shape's `reasoning_effort` and mapped onto a thinking budget for
/// Anthropic. [auto] sends nothing and leaves the model's own default.
enum ReasoningEffort {
  auto,
  low,
  medium,
  high;

  /// What the request carries, or null for nothing.
  String? get wire => this == auto ? null : name;
}

/// What each [ReasoningEffort] is called on a slider.
final reasoningEffortLabels = <ReasoningEffort, Phrase>{
  ReasoningEffort.auto: Phrase((tr) => tr.common.defaultLabel),
  ReasoningEffort.low: Phrase((tr) => tr.model.low),
  ReasoningEffort.medium: Phrase((tr) => tr.model.medium),
  ReasoningEffort.high: Phrase((tr) => tr.model.high),
};
