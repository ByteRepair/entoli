import "package:collection/collection.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/sync/settings_merge.dart";

import "../data/sync/sync_hub.dart";
import "../providers.dart";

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
        .setReplyStyle(profile: profile);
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
      // In the order this device had them, then the new ones.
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

/// This device's settings as [SettingsSync] reads and writes them. Read once
/// for its effect, like `RemoteTurnDriver`: it binds itself to the hub and
/// tells it of every change but its own.
class SettingsSyncDriver implements SyncedSettings {
  SettingsSyncDriver(this._ref, this._sync) {
    _sync.settings = this;
    _watch = _ref.listen<AppSettings>(appSettingsProvider, (before, now) {
      if (_writing) return;
      if (_kept.any((kept) => kept.changed(before, now))) _sync.changed();
    });
  }

  final Ref _ref;
  final SettingsSync _sync;
  late final ProviderSubscription<AppSettings> _watch;
  late final _kept = [
    for (final kind in SyncedKind.all)
      switch (kind) {
        SyncedProfile() => _KeptProfile(_ref),
        SyncedProviders() => _KeptProviders(_ref),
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
