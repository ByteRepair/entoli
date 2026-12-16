import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";

import "../core/l10n/translation.dart";

/// Something a model does that one is looked for by: on a chip over the
/// models, and over the providers that have such a model.
enum ModelTrait {
  reasoning,
  seesImages,
  makesImages,
  transcribes,
  speaks,
  converses;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      reasoning => tr.models.reasoning,
      seesImages => tr.models.seesImages,
      makesImages => tr.models.makesImages,
      transcribes => tr.models.transcribes,
      speaks => tr.models.speaks,
      converses => tr.models.converses,
    },
  );

  /// Whether [info] says its model does it.
  bool describes(ModelInfo info) => switch (this) {
    reasoning => info.reasoning,
    seesImages => info.readsImages,
    makesImages => info.makesImages,
    transcribes => info.transcribes,
    speaks => info.speaks,
    converses => info.converses,
  };

  /// Whether [provider] has a model that does it: one it serves as that
  /// kind, which is its own to decide, or the one it suggests for it.
  bool _offeredBy(LlmProvider provider, List<Model> models) => switch (this) {
    reasoning => models.any((m) => m is ChatModel && m.info.reasoning),
    seesImages => models.any((m) => m is ChatModel && m.info.readsImages),
    makesImages => provider.imageModel != null,
    transcribes =>
      provider.transcriptionModel != null ||
          models.any(_is<TranscriptionModel>),
    speaks => provider.speechModel != null || models.any(_is<SynthesisModel>),
    converses =>
      provider.liveModel != null || models.any(_is<SpeechToSpeechModel>),
  };

  static bool _is<T extends Model>(Model model) => model is T;

  /// What [provider]'s models do between them, going by [catalog].
  static Set<ModelTrait> of(LlmProvider provider, ModelCatalog catalog) {
    final models = provider.offered(catalog, ModelHost.resolving()).toList();
    return {
      for (final trait in values)
        if (trait._offeredBy(provider, models)) trait,
    };
  }
}
