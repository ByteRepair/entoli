import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/project_settings.dart";

import "../../data/sync/peers.dart" show PeerStatus;
import "../../providers.dart";

/// A device and the projects on it: this one, or one it is paired with.
abstract class Device {
  Device(this._ref);

  final Ref _ref;

  /// Whether what is on it can be changed now.
  ProviderListenable<bool> get online;

  /// The projects the user made on it, null until they are known.
  ProviderListenable<List<String>?> get projects;

  /// Throws where it was not made.
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
  });
}

class ThisDevice extends Device {
  ThisDevice(super.ref);

  @override
  final ProviderListenable<bool> online = Provider((_) => true);

  @override
  ProviderListenable<List<String>?> get projects =>
      projectListProvider.select((listed) => listed.value);

  @override
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
  }) async {
    await _ref.read(chatRepositoryProvider).createProject(name);
    final settings = _ref.read(projectSettingsProvider(name).notifier);
    if (omada) await settings.setOmada(true);
    if (description != null) await settings.setDescription(description);
    _ref.invalidate(projectListProvider);
  }
}

class PeerDevice extends Device {
  PeerDevice(super.ref, this.id);

  final String id;

  /// What the user calls it, null once it is no longer paired.
  ProviderListenable<String?> get name =>
      syncPeersProvider.select((peers) => peers[id]?.name);

  @override
  ProviderListenable<bool> get online => syncPeersProvider.select(
    (peers) => peers[id]?.status == PeerStatus.online,
  );

  @override
  ProviderListenable<List<String>?> get projects =>
      deviceProjectsProvider.select((listed) => listed[id]);

  @override
  Future<void> createProject(
    String name, {
    bool omada = false,
    String? description,
  }) async {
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

/// The device of an id, null being this one.
final deviceProvider = Provider.family<Device, String?>(
  (ref, id) => id == null ? ThisDevice(ref) : PeerDevice(ref, id),
);
