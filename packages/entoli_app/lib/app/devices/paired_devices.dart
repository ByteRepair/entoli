import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/peers.dart" show PeerState;
import "../../providers.dart";

/// The paired devices, by name.
final pairedDevicesProvider = Provider<List<PeerState>>(
  (ref) =>
      ref.watch(syncPeersProvider).values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
);

/// The paired devices, those iCloud Sync keeps ([SyncHub.keepsListed]) apart
/// from the rest, each by name.
class PairedDeviceGroups {
  const PairedDeviceGroups(this.byHand, this.iCloud);

  final List<PeerState> byHand;
  final List<PeerState> iCloud;

  bool get isEmpty => byHand.isEmpty && iCloud.isEmpty;
}

final pairedDeviceGroupsProvider = Provider<PairedDeviceGroups>((ref) {
  final hub = ref.watch(syncHubProvider);
  // The hub reads the switch when asked; watched so a flip regroups.
  ref.watch(appSettingsProvider.select((s) => s.icloudSync));
  final groups = PairedDeviceGroups([], []);
  for (final device in ref.watch(pairedDevicesProvider)) {
    (hub.keepsListed(device) ? groups.iCloud : groups.byHand).add(device);
  }
  return groups;
});

/// Dials every paired device not connected yet, null where there is none.
final connectAllProvider = Provider<void Function()?>((ref) {
  final devices = ref.watch(pairedDevicesProvider);
  if (devices.every((device) => device.status.isEngaged)) return null;
  return ref.watch(syncHubProvider).connectAll;
});
