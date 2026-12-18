import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_server.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart"
    show McpChallenge;
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/mcp_server_editor.dart";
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

  /// The names of [server]'s secrets that hold no value.
  List<String> unset(McpServerConfig server) => [
    for (final name in server.secretNames)
      if (secretOf(server, name)?.isNotEmpty != true) name,
  ];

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
    await keep(server.id, tokens);
  }

  Future<void> signOut(McpServerConfig server) => keep(server.id, null);

  /// Keeps [tokens] as server [id]'s sign-in, or forgets it where null.
  Future<void> keep(String id, McpTokens? tokens) async {
    await _vault.keep(id, tokens);
    await _ref.read(mcpServersProvider).forget(id);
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

/// The servers as the agent changes them, at the user's asking: through the
/// same lists Settings edits, so a server it adds is one the page shows.
class AgentMcpEditor implements McpServerEditor {
  AgentMcpEditor(this._lists, this._hub);

  final McpServerLists Function() _lists;
  final McpServers _hub;

  static ScopeAddress _at(McpLevel level, String? project) => switch (level) {
    McpLevel.app => const AppAddress(),
    McpLevel.project => ProjectAddress(project),
  };

  @override
  bool get runsLocal => _hub.transports.runsLocal;

  @override
  List<McpServerEntry> serversOf(String? project) {
    final at = ProjectAddress(project);
    return [
      for (final (:server, :on) in _lists().inherited(at))
        (server: server, level: McpLevel.app, on: on),
      for (final server in _lists().own(at))
        (server: server, level: McpLevel.project, on: server.enabled),
    ];
  }

  /// Asks the level itself, which the chat's view of it may not show: a
  /// project's own server hides the app's of its name.
  @override
  bool nameFree(String name, McpLevel level, String? project) =>
      _lists().nameFree(_at(level, project), name);

  @override
  Future<void> add(McpServerConfig server, McpLevel level, String? project) =>
      _lists().save(_at(level, project), server);

  @override
  Future<void> remove(
    McpServerConfig server,
    McpLevel level,
    String? project,
  ) => _lists().remove(_at(level, project), server);

  @override
  List<String> unset(McpServerConfig server) => _lists().unset(server);

  @override
  Future<McpReach> reach(McpServerConfig server) => reachMcp(_hub, server);
}

/// Connects to [server], to say whether it answers.
Future<McpReach> reachMcp(McpServers hub, McpServerConfig server) async {
  try {
    return McpReached((await hub.connectionTo(server).listTools()).length);
  } on McpSignInNeeded {
    return const McpWantsSignIn();
  } on McpException catch (e) {
    return McpUnreached(e.message);
  }
}

final mcpSetupsProvider = Provider(McpSetups.new);

/// What a setup card does for a chat that runs on this device, its own or
/// a paired device's mirror asking: the values go to this device's secret
/// store and the sign-in to its vault.
class McpSetups {
  McpSetups(this._ref);

  final Ref _ref;

  McpServers get _hub => _ref.read(mcpServersProvider);
  McpServerLists get _lists => _ref.read(mcpServerListsProvider);
  McpAccounts get _accounts => _ref.read(mcpAccountsProvider);

  /// Server [id] as chat [chatId]'s project has it.
  Future<McpServerConfig?> _server(String chatId, String id) async {
    final project = await _ref.read(chatRepositoryProvider).projectOf(chatId);
    return _hub.configuredFor(project).where((s) => s.id == id).firstOrNull;
  }

  Future<McpSetupState> stateOf(String chatId, McpSetup setup) async {
    final server = await _server(chatId, setup.server);
    if (server == null) return const McpSetupGone();
    return McpSetupHere(
      unset: _lists.unset(server),
      signIn:
          !_accounts.signedIn(server) &&
          (setup.signIn || _hub.connectionTo(server).status is McpNeedsSignIn),
    );
  }

  /// Keeps [values] for server [id], of the names it has, or [tokens] as
  /// its sign-in: whether it then asks for one, or null where chat [chatId]
  /// has no such server.
  Future<bool?> keep(
    String chatId,
    String id, {
    Map<String, String> values = const {},
    McpTokens? tokens,
  }) async {
    final server = await _server(chatId, id);
    if (server == null) return null;
    final kept = {
      for (final MapEntry(:key, :value) in values.entries)
        if (server.secretNames.contains(key) && value.isNotEmpty)
          server.secretKeyOf(key): value,
    };
    await _ref.read(appSecretsProvider).setMcpSecrets(kept);
    // A secret is not in the settings the sync watches.
    if (kept.isNotEmpty && _hub.global.any((s) => s.id == id)) {
      _ref.read(settingsSyncProvider)?.changed();
    }
    tokens == null ? await _hub.forget(id) : await _accounts.keep(id, tokens);
    if (_lists.unset(server).isNotEmpty || _accounts.signedIn(server)) {
      return false;
    }
    // Bounded: the card waits on it, and a mirror's request gives up at 30s.
    final reach = await reachMcp(_hub, server).timeout(
      const Duration(seconds: 15),
      onTimeout: () => const McpUnreached("no answer"),
    );
    return reach is McpWantsSignIn;
  }

  /// Signs the user in to server [id] of chat [chatId] in their browser.
  Future<void> signIn(String chatId, String id) async {
    final server = await _server(chatId, id);
    if (server is! RemoteMcpServer) {
      throw const McpSetupError(McpSetupFailure.gone);
    }
    await _accounts.signIn(server);
  }
}
