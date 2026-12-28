import "dart:async";

import "../../model/config.dart";
import "../../model/link_launcher.dart";
import "../../model/log.dart";
import "../../model/mcp_server_config.dart";
import "../../model/settings/keys.dart";
import "../../model/settings/origin.dart";
import "../../model/settings/settings_repo.dart";
import "mcp_server.dart";
import "mcp_connection.dart";
import "mcp_version_memory.dart";
import "protocol/mcp_session.dart";

/// The app's MCP servers: which a project's turns may reach, and one
/// connection to each, kept while its configuration stays as it is.
class McpServers {
  McpServers({
    required this.config,
    required this.settings,
    required this.transports,
    required this.client,
    required this.launcher,
  });

  final AppConfig config;

  /// Where the servers are configured: this device's app and project settings.
  final SettingsRepo settings;

  final McpTransports transports;
  final McpClientInfo client;

  /// Where a page a server asks the user to visit is opened.
  final LinkLauncher launcher;

  final _connections = <String, McpConnection>{};

  late final _versions = McpVersionMemory(
    config.fs,
    config.mcpVersionsFile,
    appVersion: client.version,
  );

  /// What the app configures, for every project.
  List<McpServerConfig> get global =>
      settings.appAt(SettingsOrigin.here).doc.of(SettingKeys.mcpServers);

  /// The servers a turn in [project] may reach: the app's, less those the
  /// project switched off and those its own replace by name, then its own;
  /// each one that is on and that this device can start.
  List<McpServerConfig> reachableFrom(String? project) => [
    for (final server in configuredFor(project))
      if (server.enabled && (server is! LocalMcpServer || transports.runsLocal))
        server,
  ];

  /// [reachableFrom] with those switched off included.
  List<McpServerConfig> configuredFor(String? project) {
    final projectDoc = settings
        .projectAt(SettingsOrigin.here, project: project)
        .doc;
    final own = projectDoc.read(SettingKeys.mcpServers) ?? const [];
    return [
      for (final (:server, :on) in inheritedRows(
        global,
        own: own,
        off: projectDoc.read(SettingKeys.mcpServersOff),
      ))
        if (on) server,
      ...own,
    ];
  }

  /// The connection to [server]. One whose configuration changed since it
  /// was opened is closed, and a new one opened.
  McpConnection connectionTo(McpServerConfig server) {
    final kept = _connections[server.id];
    if (kept != null && kept.config == server) return kept;
    if (kept != null) unawaited(_close(kept));
    return _connections[server.id] = McpConnection(
      server,
      transports,
      client,
      _versions,
    );
  }

  /// Closes the connection to the server [id], as when it is deleted or
  /// signed out of.
  Future<void> forget(String id) async {
    final kept = _connections.remove(id);
    if (kept != null) await _close(kept);
    await _versions.forget(id);
  }

  Future<void> closeAll() async {
    final all = [..._connections.values];
    _connections.clear();
    await Future.wait(all.map(_close));
  }

  static Future<void> _close(McpConnection connection) async {
    try {
      await connection.close();
    } on Object catch (e) {
      logFailure("mcp", "closing ${connection.config.name} failed", e);
    }
  }

  /// [project]'s servers as one turn's connectors. [attended] is whether
  /// the turn has the user to answer what a server asks.
  List<McpServer> forTurn(String? project, {required bool attended}) => [
    for (final server in reachableFrom(project))
      McpServer(connectionTo(server), attended: attended, launcher: launcher),
  ];
}

/// The app's [global] servers as a project gets them: each on unless the
/// project switched it [off] by id, and none it replaces by a name of its
/// [own].
List<({McpServerConfig server, bool on})> inheritedRows(
  List<McpServerConfig> global, {
  required List<McpServerConfig> own,
  Iterable<String>? off,
}) {
  final switchedOff = {...?off};
  final replaced = {for (final server in own) server.name};
  return [
    for (final server in global)
      if (!replaced.contains(server.name))
        (server: server, on: !switchedOff.contains(server.id)),
  ];
}
