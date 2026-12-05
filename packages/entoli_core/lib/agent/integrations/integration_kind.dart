/// What an integration is, whether or not this device runs one: the id an
/// agent's `tools:` list grants it by, and how it is named to the user. Held
/// apart from `Integration` because an agent's file reaches devices with no
/// implementation, and its editor still has to write the grant.
class IntegrationKind {
  const IntegrationKind({
    required this.id,
    required this.label,
    required this.description,
  });

  final String id;
  final String label;
  final String description;
}
