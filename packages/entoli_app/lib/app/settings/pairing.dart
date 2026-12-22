import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/pairing.dart" show PairingActivity;
import "../../data/sync/sync_hub.dart" show SyncHub;
import "../../providers.dart" show syncHubProvider;
export "../../data/sync/pairing.dart" show PairingActivity, PairingStage;

class PairingFlow {
  const PairingFlow(this._hub);

  final SyncHub _hub;

  ValueListenable<PairingActivity?> get activity => _hub.pairing;

  Future<void> openWindow() => _hub.startPairingWindow();

  void closeWindow() => _hub.cancelPairingWindow();

  Future<void> join(String code) => _hub.pairWith(code);

  void confirm(bool match) => _hub.confirmPairing(match);

  void cancel() => _hub.cancelPairing();
}

final pairingFlowProvider = Provider<PairingFlow>(
  (ref) => PairingFlow(ref.watch(syncHubProvider)),
);
