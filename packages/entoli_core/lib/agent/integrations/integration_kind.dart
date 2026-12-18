import "../../model/l10n/translation.dart";
import "../connectors/connector_kind.dart";

/// What an integration is, whether or not this device runs one: the id an
/// agent's `tools:` list grants it by, and how it is named to the user. Held
/// apart from `Integration` because an agent's file reaches devices with no
/// implementation, and its editor still has to write the grant.
///
/// A kind with a [parent] is a sub-integration: a part of its parent the user
/// consents to on its own, being a separate permission or a larger reach. It
/// works only while its parent does, and the lists draw it under it.
class IntegrationKind implements ConnectorKind {
  IntegrationKind({
    required this.id,
    required this.label,
    required this.description,
    this.parent,
    String? skill,
  }) : skill = skill ?? parent?.skill;

  @override
  final String id;
  @override
  final Phrase label;
  @override
  final Phrase description;
  final IntegrationKind? parent;

  /// The skill whose loading shows the model its tools, a sub-integration's
  /// being its parent's. Null where they are shown from the start.
  @override
  final String? skill;

  /// This kind and the kinds above it, the topmost first.
  List<IntegrationKind> get lineage => [...?parent?.lineage, this];

  /// Whether a tool list that [grants] ids grants this kind: a
  /// sub-integration only with every integration above it.
  @override
  bool grantedBy(bool Function(String id) grants) =>
      lineage.every((kind) => grants(kind.id));
}
