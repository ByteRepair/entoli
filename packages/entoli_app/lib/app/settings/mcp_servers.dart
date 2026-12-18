import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_server.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart"
    show McpChallenge;
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../prompts/agent_grants.dart";
import "../settings_sync.dart" show settingsSyncProvider;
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

  SettingsScope _scope(ScopeAddress at) => scopeAt(ActingReader(_ref), at);

  /// Whether this device can add a local server at all.
  bool get runsLocal => _hub.transports.runsLocal;

  /// The servers [at]'s level adds of its own.
  List<McpServerConfig> own(ScopeAddress at) =>
      _scope(at).own(SettingKeys.mcpServers) ?? const [];

  /// The app's servers as the project [at] gets them, each on unless the
  /// project switched it off or the app's is. Empty at the app's level, and
  /// for one the project replaces with a server of its own of that name.
  List<McpServerRow> inherited(ScopeAddress at) => at is ProjectAddress
      ? [
          for (final (:server, :on) in inheritedRows(
            _hub.global,
            own: own(at),
            off: _scope(at).own(SettingKeys.mcpServersOff),
          ))
            (server: server, on: on && server.enabled),
        ]
      : const [];

  /// Whether [name] is free at [at]'s level for a server other than [id].
  bool nameFree(ScopeAddress at, String name, {String? id}) =>
      !own(at).any((server) => server.name == name && server.id != id);

  /// Adds [server] at [at]'s level, or replaces the one of its id, with
  /// [secrets] by name: a value, or null to clear it, and a remote server's
  /// [clientSecret] where it has a client id of the user's. A server that
  /// ends up on is granted to every agent.
  Future<void> save(
    ScopeAddress at,
    McpServerConfig server, {
    Map<String, String?> secrets = const {},
    String? clientSecret,
  }) async {
    final servers = own(at);
    final before = servers.where((s) => s.id == server.id).firstOrNull;
    // A server that changed kind keeps its secrets under another key.
    final dropped = before?.secretNames.toSet().difference(
      before.runtimeType == server.runtimeType
          ? server.secretNames.toSet()
          : const <String>{},
    );
    await _secrets.setMcpSecrets({
      for (final MapEntry(:key, :value) in secrets.entries)
        server.secretKeyOf(key): value,
      for (final name in dropped ?? const <String>{})
        before!.secretKeyOf(name): null,
      if (server case RemoteMcpServer(:final clientSecretKey, :final clientId))
        clientSecretKey: clientId == null ? null : clientSecret,
    });
    await _write(at, [
      for (final s in servers) s.id == server.id ? server : s,
      if (before == null) server,
    ]);
    // A secret is not in the settings the sync watches.
    if (at is AppAddress) _ref.read(settingsSyncProvider)?.changed();
    await _hub.forget(server.id);
    if (before != null && before.name != server.name) {
      await _ref
          .read(agentGrantsProvider)
          .grantRenamed(
            McpServerKind.idOf(before.name),
            McpServerKind.idOf(server.name),
          );
    }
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

  /// [server]'s client secret, kept for the client id the user gave it.
  String? clientSecretOf(RemoteMcpServer server) =>
      _secrets.mcpSecret(server.clientSecretKey);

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
    final hub = _ref.read(mcpServersProvider);
    // Where the server's refusal said its sign-in is described.
    final challenge = switch (hub.connectionTo(server).status) {
      McpNeedsSignIn(:final needed) => McpChallenge(
        status: 401,
        resourceMetadata: needed.resourceMetadata,
        scope: needed.scope,
      ),
      _ => null,
    };
    final tokens = await _ref
        .read(mcpSignInProvider)
        .signIn(
          server.url,
          challenge: challenge,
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
/// a fresh one each time it changes. A connection closed, by a sign-in or a
/// save, is followed by the one opened in its place.
final mcpStatusProvider = StreamProvider.autoDispose
    .family<McpStatus, McpServerConfig>((ref, server) async* {
      final hub = ref.watch(mcpServersProvider);
      var connection = hub.connectionTo(server);
      while (true) {
        yield connection.status;
        yield* connection.statuses;
        final next = hub.connectionTo(server);
        if (identical(next, connection)) return;
        connection = next;
      }
    });

/// What a server offers, for its page to list.
typedef McpOfferings = ({
  List<McpToolInfo> tools,
  List<McpPromptInfo> prompts,
  List<McpResourceInfo> resources,
});

/// What [server] offers, asked for once its page is open: connecting to it
/// is what the asking does.
final mcpOfferingsProvider = FutureProvider.autoDispose
    .family<McpOfferings, McpServerConfig>((ref, server) {
      final connection = ref.watch(mcpServersProvider).connectionTo(server);
      return connection.use((session) async {
        final offers = session.discovery.capabilities;
        final lists = await Future.wait<List<Object>>([
          connection.listTools(),
          if (offers.prompts) session.prompts() else Future.value(const []),
          if (offers.resources) session.resources() else Future.value(const []),
        ]);
        return (
          tools: lists[0].cast<McpToolInfo>(),
          prompts: lists[1].cast<McpPromptInfo>(),
          resources: lists[2].cast<McpResourceInfo>(),
        );
      });
    });

/// The prompts [server] offers, for the skills page to list.
final mcpPromptsProvider = FutureProvider.autoDispose
    .family<List<McpPromptInfo>, McpServerConfig>((ref, server) {
      final connection = ref.watch(mcpServersProvider).connectionTo(server);
      return connection.use(
        (session) async => session.discovery.capabilities.prompts
            ? await session.prompts()
            : const <McpPromptInfo>[],
      );
    });
