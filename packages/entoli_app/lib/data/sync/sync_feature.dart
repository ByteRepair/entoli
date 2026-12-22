import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";

/// One thing two devices do over a connection, both of its ends.
abstract interface class SyncFeature {
  /// [message] from [peer], one of the arms the hub routes here, in arrival
  /// order; returns once whatever must be done before the peer's next message
  /// has been, and work that would hold the peer up is left running.
  Future<void> handle(LivePeer peer, SyncMessage message);
}
