import "dart:async";

import "package:collection/collection.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/sync/settings_merge.dart";
import "package:entoli_core/transcript/reader.dart" show ActingReader;

import "../data/sync/sync_hub.dart";
import "../providers.dart";
import "prompts/agent_grants.dart";
import "settings/scope.dart";

/// Where one [SyncedKind] is kept on this device.
abstract class _Kept {
  const _Kept(this._ref);

  final Ref _ref;

  AppSettings get _settings => _ref.read(appSettingsProvider);

  bool changed(AppSettings? before, AppSettings now);

  SyncedItems read();

  /// Makes [items], every kind's, what this one holds: see
  /// [SyncedSettings.write].
  Future<void> write(SyncedItems items, Map<String, String> replaced);
}

class _KeptProfile extends _Kept {
  const _KeptProfile(super.ref);

  @override
  bool changed(AppSettings? before, AppSettings now) =>
      before?.profile != now.profile;

  @override
  SyncedItems read() => {
    if (_settings.profile case final profile? when !profile.isEmpty)
      SyncedProfile.item: profile.toJson(),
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

/// The providers, each one's key in the secret store and its field here.
class _KeptProviders extends _Kept {
  const _KeptProviders(super.ref);

  @override
  bool changed(AppSettings? before, AppSettings now) =>
      !identical(before?.llmProviders, now.llmProviders);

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
class _KeptMcpServers extends _Kept {
  const _KeptMcpServers(super.ref);

  static const _secrets = "secrets";
  static const _clientSecret = "clientSecret";

  AppSecrets get _store => _ref.read(appSecretsProvider);

  @override
  bool changed(AppSettings? before, AppSettings now) =>
      before?.syncMcpServers != now.syncMcpServers ||
      !const ListEquality<McpServerConfig>().equals(
        before?.doc.read(SettingKeys.mcpServers),
        now.doc.read(SettingKeys.mcpServers),
      );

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
    await scopeAt(
      ActingReader(_ref),
      const AppAddress(),
    ).write(SettingKeys.mcpServers, servers);
    await _grant([
      for (final (:server, item: _) in incoming)
        (server: server, was: before[server.id]),
    ]);
  }

  /// Every enabled server this device syncs granted to its agents as adding
  /// one is: what switching MCP sync on does, and a pair sharing the servers
  /// anew, for a device that synced before there was a grant to make.
  Future<void> grantHeld() => _grant([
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
/// hub and tells it of every change but its own.
class SettingsSyncDriver implements SyncedSettings {
  SettingsSyncDriver(this._ref, this._sync) {
    _sync.settings = this;
    _watch = _ref.listen<AppSettings>(appSettingsProvider, (before, now) {
      if (_writing) return;
      if (before?.syncMcpServers == false && now.syncMcpServers) {
        unawaited(_mcpServers.grantHeld());
      }
      if (_kept.any((kept) => kept.changed(before, now))) _sync.changed();
    });
  }

  final Ref _ref;
  final SettingsSync _sync;
  late final ProviderSubscription<AppSettings> _watch;
  late final _mcpServers = _KeptMcpServers(_ref);
  late final _kept = [
    for (final kind in SyncedKind.all)
      switch (kind) {
        SyncedProfile() => _KeptProfile(_ref),
        SyncedProviders() => _KeptProviders(_ref),
        SyncedMcpServers() => _mcpServers,
      },
  ];

  /// A merge landing, which the peer it came from already holds.
  var _writing = false;

  @override
  SyncedItems read() => {for (final kept in _kept) ...kept.read()};

  @override
  Future<void> write(
    SyncedItems items, {
    Map<String, String> replaced = const {},
  }) async {
    _writing = true;
    try {
      for (final kept in _kept) {
        await kept.write(items, replaced);
      }
    } finally {
      _writing = false;
    }
  }

  @override
  Future<void> renewed(Set<SyncedKind> kinds) async {
    if (kinds.any((kind) => kind is SyncedMcpServers)) {
      await _mcpServers.grantHeld();
    }
  }

  void dispose() {
    _watch.close();
    if (identical(_sync.settings, this)) _sync.settings = null;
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
