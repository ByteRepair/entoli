import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_server.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../prompts/agent_grants.dart";
import "scope.dart";

final mcpServerListsProvider = Provider(McpServerLists.new);

/// One MCP server as a level's page lists it: its configuration, and
/// whether it is on there.
typedef McpServerRow = ({McpServerConfig server, bool on});

/// The MCP servers as Settings edits them, at the app's level, which every
/// project gets, or at one project's, which adds its own and may switch the
/// app's off for itself.
class McpServerLists {
  McpServerLists(this._ref);

  final Ref _ref;

  McpServers get _hub => _ref.read(mcpServersProvider);
  AppSecrets get _secrets => _ref.read(appSecretsProvider);

  SettingsScope _scope(ScopeAddress at) => scopeAt(RefReader(_ref), at);

  /// Whether this device can add a local server at all.
  bool get runsLocal => _hub.transports.runsLocal;

  /// The servers [at]'s level adds of its own.
  List<McpServerConfig> own(ScopeAddress at) =>
      _scope(at).own(SettingKeys.mcpServers) ?? const [];

  /// The app's servers as the project [at] gets them, each on unless the
  /// project switched it off or the app's is. Empty at the app's level, and
  /// for one the project replaces with a server of its own of that name.
  List<McpServerRow> inherited(ScopeAddress at) {
    if (at is! ProjectAddress) return const [];
    final scope = _scope(at);
    final off = {...?scope.own(SettingKeys.mcpServersOff)};
    final replaced = {for (final server in own(at)) server.name};
    return [
      for (final server in _hub.global)
        if (!replaced.contains(server.name))
          (server: server, on: server.enabled && !off.contains(server.id)),
    ];
  }

  /// Whether [name] is free at [at]'s level for a server other than [id].
  bool nameFree(ScopeAddress at, String name, {String? id}) =>
      !own(at).any((server) => server.name == name && server.id != id);

  /// Adds [server] at [at]'s level, or replaces the one of its id, with
  /// [secrets] by name: a value, or null to clear it. A server that ends
  /// up on is granted to every agent.
  Future<void> save(
    ScopeAddress at,
    McpServerConfig server, {
    Map<String, String?> secrets = const {},
  }) async {
    final servers = own(at);
    final before = servers.where((s) => s.id == server.id).firstOrNull;
    final dropped = before?.secretNames.toSet().difference(
      server.secretNames.toSet(),
    );
    await _secrets.setMcpSecrets({
      for (final MapEntry(:key, :value) in secrets.entries)
        server.secretKeyOf(key): value,
      for (final name in dropped ?? const <String>{})
        before!.secretKeyOf(name): null,
    });
    await _write(at, [
      for (final s in servers) s.id == server.id ? server : s,
      if (before == null) server,
    ]);
    await _hub.forget(server.id);
    if (server.enabled && !(before?.enabled ?? false)) await _grant(server);
  }

  Future<void> setEnabled(
    ScopeAddress at,
    McpServerConfig server,
    bool on,
  ) async {
    await _write(at, [
      for (final s in own(at)) s.id == server.id ? s.withEnabled(on) : s,
    ]);
    if (!on) await _hub.forget(server.id);
    if (on) await _grant(server);
  }

  /// Switches the app's [server] on or off for the project [at] alone.
  Future<void> setInheritedOn(
    ProjectAddress at,
    McpServerConfig server,
    bool on,
  ) async {
    final off = {...?_scope(at).own(SettingKeys.mcpServersOff)};
    on ? off.remove(server.id) : off.add(server.id);
    await _scope(at).write(SettingKeys.mcpServersOff, off.toList());
    if (on) await _grant(server);
  }

  /// Removes [server] and everything kept for it: its secrets, its sign-in
  /// and its connection.
  Future<void> remove(ScopeAddress at, McpServerConfig server) async {
    await _write(at, [
      for (final s in own(at))
        if (s.id != server.id) s,
    ]);
    await _secrets.setMcpSecrets({
      for (final key in _secrets.mcpSecretsUnder(server.secretPrefix).keys)
        key: null,
    });
    await _hub.forget(server.id);
  }

  /// [server]'s secret of [name], for its form to show.
  String? secretOf(McpServerConfig server, String name) =>
      _secrets.mcpSecret(server.secretKeyOf(name));

  Future<void> _write(ScopeAddress at, List<McpServerConfig> servers) =>
      _scope(at).write(SettingKeys.mcpServers, servers);

  Future<void> _grant(McpServerConfig server) => _ref
      .read(agentGrantsProvider)
      .grantEverywhere(McpServerKind.idOf(server.name));
}

final mcpAccountsProvider = Provider(McpAccounts.new);

/// The user's sign-ins to remote servers, which stay this device's.
class McpAccounts {
  McpAccounts(this._ref);

  final Ref _ref;

  McpTokenVault get _vault =>
      SecretMcpTokenVault(_ref.read(appSecretsProvider));

  bool signedIn(McpServerConfig server) => _vault.tokensOf(server.id) != null;

  /// Signs the user in to [server] in their browser, throwing what went
  /// wrong as an `McpException` to show them.
  Future<void> signIn(RemoteMcpServer server) async {
    final secret = _ref
        .read(appSecretsProvider)
        .mcpSecret(server.clientSecretKey);
    final tokens = await _ref
        .read(mcpSignInProvider)
        .signIn(
          server.url,
          own: server.clientId == null
              ? null
              : McpClient(server.clientId!, secret),
        );
    await _vault.keep(server.id, tokens);
    await _ref.read(mcpServersProvider).forget(server.id);
  }

  Future<void> signOut(McpServerConfig server) async {
    await _vault.keep(server.id, null);
    await _ref.read(mcpServersProvider).forget(server.id);
  }
}

/// The connection to [server] as it stands, for its page: its status, and
/// a fresh one each time it changes.
final mcpStatusProvider = StreamProvider.autoDispose
    .family<McpStatus, McpServerConfig>((ref, server) async* {
      final connection = ref.watch(mcpServersProvider).connectionTo(server);
      yield connection.status;
      yield* connection.statuses;
    });
