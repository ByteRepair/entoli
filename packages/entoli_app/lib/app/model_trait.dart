import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";

import "../core/l10n/translation.dart";
import "model_role.dart";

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

  /// Whether [model], as its provider serves it, does it.
  bool has(Model model) => switch (this) {
    reasoning => model is ChatModel && model.info.reasoning,
    seesImages => model is ChatModel && model.info.readsImages,
    makesImages => ModelRole.image.offers(model),
    transcribes => ModelRole.transcription.offers(model),
    speaks => ModelRole.speech.offers(model),
    converses => ModelRole.speechToSpeech.offers(model),
  };

  /// What [models], one model as each kind it is served as, do.
  static Set<ModelTrait> among(Iterable<Model> models) => {
    for (final trait in values)
      if (models.any(trait.has)) trait,
  };

  /// The model [provider] suggests for it, which no catalog has to list.
  String? _suggestedBy(LlmProvider provider) => switch (this) {
    reasoning || seesImages => null,
    makesImages => provider.imageModel,
    transcribes => provider.transcriptionModel,
    speaks => provider.speechModel,
    converses => provider.liveModel,
  };

  /// What [provider]'s models do between them, going by [catalog].
  static Set<ModelTrait> of(LlmProvider provider, ModelCatalog catalog) {
    final models = provider.offered(catalog, ModelHost.resolving()).toList();
    return {
      for (final trait in values)
        if (trait._suggestedBy(provider) != null || models.any(trait.has))
          trait,
    };
  }
}
