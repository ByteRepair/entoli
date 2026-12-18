import "../../model/l10n/translation.dart";
import "../connectors/connector.dart";
import "../connectors/connector_tool.dart";
import "../tools/agent_tool.dart";
import "../tools/turn.dart";
import "integration_kind.dart";
import "integration_settings.dart";

export "../connectors/connector.dart";
export "../connectors/connector_tool.dart";
export "integration_kind.dart";
export "integration_settings.dart";
export "picked_folders.dart";

/// Something on the device the agent may reach — the location, the
/// calendar — and the tools it reaches it with. The domain subclass
/// (`LocationIntegration`) declares what the integration does and builds the
/// tools once over it; each platform's subclass implements the data and the
/// permission calls and nothing else, so two platforms cannot disagree about
/// what a tool means.
///
/// An integration may have [children], its sub-integrations: each has a kind
/// whose parent is this one's, a switch and a permission of its own, and
/// works only while this one does.
abstract class Integration extends Connector {
  @override
  IntegrationKind get kind;

  @override
  ToolGroup get group => ToolGroup.integrations;

  @override
  bool offeredUnder(AgentCapabilities caps) => caps.integrations;

  /// Where what the user sees about this device's implementation differs
  /// from the kind's: an approximate source says so.
  Phrase get description => kind.description;

  /// The sub-integrations this device implements.
  List<Integration> get children => const [];

  /// Whether this device has what the integration reaches: a mail account
  /// to draft from, Evolution's calendar server. One that has not is not
  /// listed, rather than offered and failing.
  Future<bool> available() async => true;

  /// Opens the system's settings at this app, where a denied permission is
  /// given back.
  Future<void> openSystemSettings();

  /// What the user fills in for it, under the pencil beside its switch.
  List<IntegrationField> get fields => const [];

  /// What the user set for [fields], the secrets among them: handed over by
  /// `DeviceIntegrations` before anything is asked of this integration, and
  /// again on each save.
  SettingsDocument settings = SettingsDocument(root: true);

  /// Puts [values] to work before they are saved, signing in with them,
  /// and throws what the user is told where they do not work.
  Future<void> checkSettings(SettingsDocument values) async {}
}

/// An integration reached with what the user filled in rather than through
/// the system: no permission to ask for, and [ConnectorAccess.unset] until
/// every field it needs is filled.
mixin NeedsSettings on Integration {
  @override
  Future<ConnectorAccess> access() async =>
      fields.every((field) => field.filledIn(settings))
      ? ConnectorAccess.granted
      : ConnectorAccess.unset;

  @override
  Future<ConnectorAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}
}

/// An integration's tool: the connector's call template, over the
/// integration it reaches. Most need nothing of the turn and are an
/// [IntegrationCallTool]; one that copies a file into the workspace needs its
/// paths.
abstract class IntegrationTurnTool<R> extends ConnectorCallTool<R> {
  IntegrationTurnTool(super.offer);

  Integration get integration;

  @override
  Connector get connector => integration;
}

/// An integration's tool whose work needs nothing of the turn it runs in.
abstract class IntegrationCallTool<R> extends IntegrationTurnTool<R> {
  IntegrationCallTool(super.offer);

  /// The work. Its answer is sent as JSON, a string as it is.
  Future<Object?> perform(R request);

  @override
  Future<Object?> performIn(Turn turn, R request) => perform(request);
}

/// An integration's tool that reads, and takes no arguments.
abstract class IntegrationReadTool extends IntegrationCallTool<void> {
  IntegrationReadTool(super.offer);

  @override
  Map<String, dynamic> get schema => const {"type": "object", "properties": {}};

  @override
  void parse(ToolArgs args) {}
}

/// An integration no system permission stands in front of: switching it on
/// is the consent.
mixin NeedsNoPermission on Integration {
  @override
  Future<ConnectorAccess> access() async => ConnectorAccess.granted;

  @override
  Future<ConnectorAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}
}
