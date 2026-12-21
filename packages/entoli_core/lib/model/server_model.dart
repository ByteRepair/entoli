import "model_info.dart";

/// What an endpoint says of one of the models it lists, each property null
/// where it says nothing of it: what models.dev says fills the rest
/// (`ModelCatalog.lookup`).
class ServerModel {
  const ServerModel(
    this.id, {
    this.name,
    this.talks,
    this.toolCall,
    this.readsImages,
    this.reasoning,
    this.context,
  });

  final String id;
  final String? name;
  final bool? talks;
  final bool? toolCall;
  final bool? readsImages;
  final bool? reasoning;
  final int? context;

  /// Whether it says anything at all.
  bool get saysNothing =>
      name == null &&
      talks == null &&
      toolCall == null &&
      readsImages == null &&
      reasoning == null &&
      context == null;

  /// What it says, and [known] for the rest.
  ModelInfo over(ModelInfo known) => known.copyWith(
    id: id,
    name: name,
    talks: talks,
    toolCall: toolCall,
    readsImages: readsImages,
    reasoning: reasoning,
    context: context,
  );

  @override
  bool operator ==(Object other) =>
      other is ServerModel &&
      other.id == id &&
      other.name == name &&
      other.talks == talks &&
      other.toolCall == toolCall &&
      other.readsImages == readsImages &&
      other.reasoning == reasoning &&
      other.context == context;

  @override
  int get hashCode =>
      Object.hash(id, name, talks, toolCall, readsImages, reasoning, context);
}
