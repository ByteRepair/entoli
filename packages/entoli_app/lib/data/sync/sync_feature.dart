import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";

/// One thing two devices do over a connection, both of its ends.
abstract interface class SyncFeature {
  /// [message] from [peer], one of the arms the hub routes here, in arrival
  /// order; returns once whatever must be done before the peer's next message
  /// has been, and work that would hold the peer up is left running.
  Future<void> handle(LivePeer peer, SyncMessage message);
}

/// A feature that replicates a [DataNamespace] the store holds no document of
/// ([DataReplication.log]): it answers the arms of that namespace's own wire,
/// on both ends.
abstract interface class NamespaceReplicator implements SyncFeature {
  /// The namespace whose data this is the replicator of. A namespace names its
  /// replicator here, once, and the hub routes the namespace's arms by asking
  /// the table for it.
  DataNamespace get namespace;
}

/// The replicator bound to each namespace that crosses on a wire of its own,
/// keyed by the namespace it names: the one place a namespace and the feature
/// that replicates it are tied together.
final class NamespaceReplicators {
  NamespaceReplicators(Iterable<NamespaceReplicator> replicators)
    : _byNamespace = {
        for (final replicator in replicators) replicator.namespace: replicator,
      } {
    for (final namespace in _byNamespace.keys) {
      // A namespace the store holds a document of travels as stamped keys, so
      // binding a feature to it would leave the document unserved.
      if (namespace.replication != DataReplication.log) {
        throw ArgumentError.value(
          namespace,
          "replicators",
          "names a document namespace, not one with a wire of its own",
        );
      }
    }
  }

  final Map<DataNamespace, NamespaceReplicator> _byNamespace;

  /// The replicator [namespace] names. A namespace none is bound to is a
  /// missing registration, not something to carry on from.
  NamespaceReplicator of(DataNamespace namespace) =>
      _byNamespace[namespace] ??
      (throw StateError("no replicator is registered for $namespace"));
}
