import "../tools/agent_tool.dart";

/// What an integration is, whether or not this device runs one: the id an
/// agent's `tools:` list grants it by, and how it is named to the user. Held
/// apart from [Integration] because an agent's file reaches devices with no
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

/// What the operating system lets the app reach of an integration.
enum IntegrationAccess {
  granted,

  /// Never asked, or asked and dismissed: asking again shows the prompt.
  notAsked,

  /// Refused in a way only the system's settings can undo.
  denied,

  /// Out of the user's hands: parental controls or device management.
  restricted,
}

/// Something on the device the agent may reach — the location, the
/// calendar — and the tools it reaches it with. The domain subclass
/// (`LocationIntegration`) declares what the integration does and builds the
/// tools once over it; each platform's subclass implements the data and the
/// permission calls and nothing else, so two platforms cannot disagree about
/// what a tool means.
abstract class Integration implements ToolSource {
  IntegrationKind get kind;

  /// Where what the user sees about this device's implementation differs
  /// from the kind's: an approximate source says so.
  String get description => kind.description;

  Future<IntegrationAccess> access();

  /// Shows the system's prompt where it still will, and answers what the
  /// user picked.
  Future<IntegrationAccess> requestAccess();

  /// Opens the system's settings at this app, where a denied permission is
  /// given back.
  Future<void> openSystemSettings();
}

/// A tool of an integration. It is granted by the integration's id rather
/// than its own, so an agent's editor has one switch per integration, and
/// it is on for an agent with no `tools:` list: switching an integration on
/// is the consent, and the user expects it to work.
abstract class IntegrationTool extends AgentTool {
  IntegrationTool(super.offer);

  Integration get integration;

  @override
  String get id => integration.kind.id;

  @override
  ToolGroup get group => ToolGroup.integrations;

  @override
  bool get offered => offer.caps.integrations;
}
