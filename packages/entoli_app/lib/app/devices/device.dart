import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/translation.dart";

import "../../core/l10n/translation.dart";
import "../../data/sync/peers.dart" show PeerStatus;
import "../../providers.dart";

/// What can be changed of something a device holds.
enum Access {
  full,

  /// Only the settings kept here too, while the device is away.
  sharedOnly,

  /// Nothing, until the device is back.
  readOnly,
}

/// A device that holds projects: this one, or one it is paired with.
abstract class Device {
  Device(this._ref);

  final Ref _ref;

  /// What a page says of whose device it is showing, null for this one.
  ProviderListenable<String?> get name;

  /// Whether what is on it can be changed now.
  ProviderListenable<bool> get online;

  /// Throws where it was not made. [projectFolder] is this machine's, so only
  /// [ThisDevice] stores it.
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
    String? projectFolder,
  });
}

class ThisDevice extends Device {
  ThisDevice(super.ref);

  @override
  final ProviderListenable<String?> name = constant(null);

  @override
  final ProviderListenable<bool> online = constant(true);

  @override
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
    String? projectFolder,
  }) async {
    await _ref.read(chatRepositoryProvider).createProject(name);
    if (omada || description != null || projectFolder != null) {
      await _ref.read(projectSettingsProvider(name).notifier).putAll({
        if (omada) SettingKeys.omada: true,
        SettingKeys.description: ?description,
        SettingKeys.projectFolder: ?projectFolder,
      });
    }
    _ref.invalidate(projectListProvider);
  }
}

class PeerDevice extends Device {
  PeerDevice(super.ref, this.id);

  final String id;

  @override
  late final ProviderListenable<String?> name = Provider(
    (ref) =>
        ref.watch(syncPeersProvider.select((peers) => peers[id]?.name)) ??
        ref.watch(translationProvider).shell.theDevice,
  );

  @override
  ProviderListenable<bool> get online => syncPeersProvider.select(
    (peers) => peers[id]?.status == PeerStatus.online,
  );

  @override
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
    String? projectFolder,
  }) async {
    assert(
      projectFolder == null,
      "a paired device's project has no folder on this machine",
    );
    final made = await _ref
        .read(syncHubProvider)
        .createRemoteProject(
          id,
          name,
          settings: omada || description != null
              ? ProjectSettings(omada: omada, description: description)
              : null,
        );
    if (!made) throw StateError("$name was not made on $id");
  }
}

Provider<T> constant<T>(T value) => Provider((_) => value);

/// The device of an id, null being this one.
final deviceProvider = Provider.family<Device, String?>(
  (ref, id) => id == null ? ThisDevice(ref) : PeerDevice(ref, id),
);
