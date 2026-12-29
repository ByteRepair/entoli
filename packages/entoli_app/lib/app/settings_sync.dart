import "dart:async";

import "package:collection/collection.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart" show Setting;
import "package:entoli_core/model/settings/settings_merge.dart";

import "../data/sync/settings_sync.dart";
import "../data/sync/sync_hub.dart";
import "../providers.dart";
import "prompts/agent_grants.dart";

/// The app's codec for one of the schema's item-by-item settings: where its
/// items are kept and how they are written back.
abstract class _Node {
  const _Node(this._ref);

  final Ref _ref;

  AppSettings get _settings => _ref.read(appSettingsProvider);

  SyncedItems read();

  Future<void> write(SyncedItems items, Map<String, String> replaced);

  /// [items] as the other device's own document keeps this kind of setting,
  /// for the replica of it: what that device shares, in the shape a reader
  /// here knows. Empty for a kind that is that device's own.
  Map<String, Object?> replicaFields(SyncedItems items) => const {};

  /// Grants this device's agents the servers it keeps enabled.
  Future<void> renewed() async {}
}

/// The user's profile, its fields the one item's, so two devices editing
/// different fields both keep their edit.
class _ProfileNode extends _Node {
  const _ProfileNode(super.ref);

  @override
  SyncedItems read() => switch (_settings.profile) {
    final profile? when !profile.isEmpty => {
      SyncedProfile.item: profile.toJson(),
    },
    _ => const {},
  };

  @override
  Map<String, Object?> replicaFields(SyncedItems items) => {
    SettingKeys.profile.key: switch (SettingKeys.profile.codec.decode(
      items[SyncedProfile.item],
    )) {
      final profile? => SettingKeys.profile.codec.encode(profile),
      null => null,
    },
  };

  @override
  Future<void> write(SyncedItems items, Map<String, String> replaced) async {
    final profile = Profile.fromJson(items[SyncedProfile.item]);
    if (profile == _settings.profile) return;
    await _ref
        .read(appSettingsProvider.notifier)
        .put(SettingKeys.profile, profile);
  }
}

/// The providers, each one's key in the secret store and its fields here.
class _ProviderNode extends _Node {
  const _ProviderNode(super.ref);

  @override
  Map<String, Object?> replicaFields(SyncedItems items) {
    final providers = SettingKeys.llmProviders.portable?.decode(items);
    if (providers == null) return const {};
    return {
      SettingKeys.llmProviders.key: SettingKeys.llmProviders.codec.encode(
        providers,
      ),
    };
  }

  @override
  SyncedItems read() {
    final providers = _settings.llmProviders;
    final keys = _ref
        .read(appSecretsProvider)
        .providerKeys(providers.map((p) => p.id));
    return {
      for (final provider in providers)
        SyncedProviders.itemOf(provider.id): {
          ...provider.toPortableJson(),
          "key": ?keys[provider.id],
        },
    };
  }

  @override
  Future<void> write(SyncedItems items, Map<String, String> replaced) async {
    final held = _settings.llmProviders;
    final local = {for (final p in held) p.id: p};
    final incoming = <String, (LlmProviderConfig, String?)>{
      for (final MapEntry(:key, :value) in items.entries)
        if (SyncedProviders.idOf(key) case final id?)
          if (LlmProviderConfig.fromPortable(id, value, here: local[id])
              case final config?)
            id: (config, value["key"] as String?),
    };
    // Keys first: the list's rebuild reads the store.
    await _ref.read(appSecretsProvider).setProviderKeys({
      for (final MapEntry(key: id, value: (_, key)) in incoming.entries)
        id: key,
    });
    final providers = [
      for (final id in local.keys)
        if (incoming[id] case (final config, _)) config,
      for (final MapEntry(key: id, value: (config, _)) in incoming.entries)
        if (!local.containsKey(id)) config,
    ];
    // A list set again rebuilds every model list, so only where it moved.
    if (!const DeepCollectionEquality().equals(
      [for (final p in providers) p.toJson()],
      [for (final p in held) p.toJson()],
    )) {
      await _ref
          .read(appSettingsProvider.notifier)
          .setProviders(providers, replacedBy: replaced);
    }
  }
}

/// The remote MCP servers of the app's level, where the user has them synced
/// (Settings > Sync): a local server is a program on this machine, and a
/// sign-in this device's, so neither travels.
class _McpNode extends _Node {
  const _McpNode(super.ref);

  static const _secrets = "secrets";
  static const _clientSecret = "clientSecret";

  AppSecrets get _store => _ref.read(appSecretsProvider);

  @override
  SyncedItems read() {
    if (!_settings.syncMcpServers) return const {};
    return {
      SyncedMcpServers.optedIn: const {"on": true},
      for (final server in _settings.mcpServers.whereType<RemoteMcpServer>())
        SyncedMcpServers.itemOf(server.id): {
          ...server.toJson(),
          _secrets: {
            for (final name in server.headers)
              name: ?_store.mcpSecret(server.secretKeyOf(name)),
          },
          _clientSecret: ?_store.mcpSecret(server.clientSecretKey),
        },
    };
  }

  /// The servers this device shares as its document keeps them: the list its
  /// settings page reads, with no header's value, which is no part of it.
  /// Empty once it stops sharing them, so the replica of it holds none.
  @override
  Map<String, Object?> replicaFields(SyncedItems items) => {
    SettingKeys.mcpServers.key: SettingKeys.mcpServers.codec.encode([
      for (final MapEntry(:key, :value) in items.entries)
        if (SyncedMcpServers.idOf(key) != null)
          if (McpServerConfig.fromJson(value) case final RemoteMcpServer s) s,
    ]),
  };

  @override
  Future<void> write(SyncedItems items, Map<String, String> replaced) async {
    // The other device does not sync them, or this one: each keeps its own.
    if (!items.containsKey(SyncedMcpServers.optedIn)) return;
    final held = _settings.mcpServers;
    final local = held.whereType<LocalMcpServer>();
    final localNames = {for (final server in local) server.name};
    final incoming = [
      for (final MapEntry(:key, :value) in items.entries)
        if (SyncedMcpServers.idOf(key) != null)
          if (McpServerConfig.fromJson(value) case final RemoteMcpServer s)
            // A name this machine's own program holds stays its.
            if (!localNames.contains(s.name)) (server: s, item: value),
    ];
    final kept = {for (final (:server, item: _) in incoming) server.id};
    final secrets = <String, String?>{
      for (final (:server, :item) in incoming) ...{
        for (final MapEntry(:key, :value)
            in ((item[_secrets] as Map?) ?? const {}).entries)
          server.secretKeyOf("$key"): "$value",
        server.clientSecretKey: item[_clientSecret] as String?,
      },
      // A remote server the other device removed goes with its secrets.
      for (final server in held.whereType<RemoteMcpServer>())
        if (!kept.contains(server.id))
          for (final key in _store.mcpSecretsUnder(server.secretPrefix).keys)
            key: null,
    };
    final before = {for (final server in held) server.id: server};
    final moved = {
      for (final (:server, item: _) in incoming)
        if (before[server.id] != server ||
            secrets.entries.any(
              (e) =>
                  e.key.startsWith(server.secretPrefix) &&
                  _store.mcpSecret(e.key) != e.value,
            ))
          server.id,
      for (final id in before.keys)
        if (before[id] is RemoteMcpServer && !kept.contains(id)) id,
    };
    await _store.setMcpSecrets(secrets);
    // A connection keeps the headers it was opened with.
    final hub = _ref.read(mcpServersProvider);
    await Future.wait(moved.map(hub.forget));
    final servers = [
      ...local,
      for (final (:server, item: _) in incoming) server,
    ];
    if (const ListEquality<McpServerConfig>().equals(servers, held)) return;
    await _ref
        .read(appSettingsProvider.notifier)
        .put(SettingKeys.mcpServers, servers);
    await _grant([
      for (final (:server, item: _) in incoming)
        (server: server, was: before[server.id]),
    ]);
  }

  /// Every enabled server this device syncs granted to its agents as adding
  /// one is: what switching MCP sync on does, and a pair sharing the servers
  /// anew, for a device that synced before there was a grant to make.
  @override
  Future<void> renewed() => _grant([
    for (final server in _settings.mcpServers.whereType<RemoteMcpServer>())
      if (server.enabled) (server: server, was: null),
  ]);

  /// [grants] made to this device's agents, each [was] its server's copy here
  /// before it moved, or null for one granted as newly added. A lost grant is
  /// logged, never thrown: the settings go through regardless, and the peer's
  /// offer must still be answered.
  Future<void> _grant(
    Iterable<({McpServerConfig server, McpServerConfig? was})> grants,
  ) async {
    for (final (:server, :was) in grants) {
      try {
        await _ref.read(agentGrantsProvider).grantServer(server, was: was);
      } catch (e) {
        logFailure("mcp", "granting a synced server to the agents failed", e);
      }
    }
  }
}

/// Read once for its effect, like `RemoteTurnDriver`: it binds itself to the
/// hub's settings exchange and tells it of every change but its own.
class SettingsSyncDriver implements SyncedNodes {
  SettingsSyncDriver(this._ref, this._sync) {
    _sync.nodes = this;
    _sync.data = _data = _ref.read(appDataProvider);
    _watch = _ref.listen<AppSettings>(appSettingsProvider, (before, now) {
      if (before?.syncMcpServers == false && now.syncMcpServers) {
        unawaited(_mcp.renewed());
      }
      if (_writing > 0) {
        _dirty = true;
        return;
      }
      _sync.changed();
    });
  }

  final Ref _ref;
  final SettingsSync _sync;
  late final ProviderSubscription<AppSettings> _watch;
  late final AppData _data;
  late final _providers = _ProviderNode(_ref);
  late final _mcp = _McpNode(_ref);
  late final _profile = _ProfileNode(_ref);

  /// The codec for each item-by-item setting the schema declares, by the key
  /// it is kept under; one with no codec here travels as no items.
  late final _nodes = <String, _Node>{
    SettingKeys.llmProviders.key: _providers,
    SettingKeys.mcpServers.key: _mcp,
    SettingKeys.profile.key: _profile,
  };

  /// A merge landing, which the peer it came from already holds; a change
  /// made while one lands is told once it has.
  var _writing = 0;
  var _dirty = false;

  /// Whether this driver carries [setting]'s items.
  bool carries(Setting setting) => _nodes.containsKey(setting.key);

  _Node? _node(Setting setting) => _nodes[setting.key];

  @override
  SyncedItems read(Setting setting) => _node(setting)?.read() ?? const {};

  @override
  Map<String, Object?> replicaFields(Setting setting, SyncedItems items) =>
      _node(setting)?.replicaFields(items) ?? const {};

  @override
  Future<void> write(
    Setting setting,
    SyncedItems items, {
    Map<String, String> replaced = const {},
  }) async {
    final node = _node(setting);
    if (node == null) return;
    _writing++;
    try {
      await node.write(items, replaced);
    } finally {
      _writing--;
      if (_writing == 0 && _dirty) {
        _dirty = false;
        _sync.changed();
      }
    }
  }

  @override
  Future<void> renewed(Setting setting) async => _node(setting)?.renewed();

  void dispose() {
    _watch.close();
    if (identical(_sync.nodes, this)) _sync.nodes = null;
    if (identical(_sync.data, _data)) _sync.data = null;
  }
}

/// The hub's [SettingsSync], where the app has a hub: `main` binds it, and
/// a shell without one asks nothing.
final settingsSyncProvider = Provider<SettingsSync?>((ref) => null);

final settingsSyncDriverProvider = Provider<SettingsSyncDriver>((ref) {
  final driver = SettingsSyncDriver(
    ref,
    ref.watch(syncHubProvider).settingsSync,
  );
  ref.onDispose(driver.dispose);
  return driver;
});
