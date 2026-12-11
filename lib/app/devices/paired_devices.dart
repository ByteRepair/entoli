import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/peers.dart" show PeerState;
import "../../providers.dart";

/// The paired devices, by name.
final pairedDevicesProvider = Provider<List<PeerState>>(
  (ref) =>
      ref.watch(syncPeersProvider).values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
);

/// Dials every paired device not connected yet, null where there is none.
final connectAllProvider = Provider<void Function()?>((ref) {
  final devices = ref.watch(pairedDevicesProvider);
  if (devices.every((device) => device.status.isEngaged)) return null;
  return ref.watch(syncHubProvider).connectAll;
});
