import "dart:async";

import "package:flutter/foundation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "framing.dart";

enum PeerStatus {
  connecting,
  online,
  offline,

  /// Offline because a user disconnected it, on either device: it stays so
  /// until one of them connects it.
  disconnected,
  error;

  /// Whether this is a connection, held or being made: the moment a hold is
  /// wanted most is the one before the channel exists.
  bool get isEngaged => this == online || this == connecting;

  /// Whether a device with this status is one to go and find: not connected,
  /// and not so by the user's choice.
  bool get isOutOfReach => this == offline || this == error;
}

/// A paired device as the Sync page draws it. By value, so republishing the
/// same list is not a change — the page copies and sorts on every one.
class PeerState {
  PeerState({
    required this.deviceId,
    required this.name,
    required this.status,
    this.error,
    this.viaCloud = false,
  });

  final String deviceId;
  final String name;
  final PeerStatus status;
  final String? error;

  /// Paired through iCloud rather than by hand (`PairedDevice.viaCloud`).
  final bool viaCloud;

  PeerState copyWith({bool? viaCloud}) => PeerState(
    deviceId: deviceId,
    name: name,
    status: status,
    error: error,
    viaCloud: viaCloud ?? this.viaCloud,
  );

  @override
  bool operator ==(Object other) =>
      other is PeerState &&
      other.deviceId == deviceId &&
      other.name == name &&
      other.status == status &&
      other.error == error &&
      other.viaCloud == viaCloud;

  @override
  int get hashCode => Object.hash(deviceId, name, status, error, viaCloud);
}

/// One live connection, and the queue that keeps a peer's messages in the
/// order they arrived.
class LivePeer {
  LivePeer(
    this.channel, {
    required this.deviceId,
    required this.deviceName,
    required this._onClose,
  });

  final SecureChannel channel;
  final String deviceId;

  /// The peer's name as the handshake gave it — the address book's where the
  /// pair is known there, its own hello name otherwise. Establish-time only:
  /// every screen that can move a name reads the [PeerState] a rename
  /// updates, with this as their fallback.
  final String deviceName;
  final void Function() _onClose;
  final _gone = Completer<void>();

  /// Or closing, and listed until it has.
  bool get isClosed => _gone.isCompleted;

  /// What is waited for of the peer on this connection.
  final _awaited = <Completer<Object?>>{};

  /// What [completer] is given, or null once this connection is over, a
  /// newer one's taking its place included. With no [timeout], for as long as
  /// that takes.
  Future<T?> wait<T>(
    Completer<T?> completer, {
    Duration? timeout,
    void Function()? onTimeout,
  }) async {
    if (isClosed && !completer.isCompleted) return null;
    _awaited.add(completer);
    try {
      final answer = completer.future;
      if (timeout == null) return await answer;
      return await answer.timeout(
        timeout,
        onTimeout: () {
          onTimeout?.call();
          return null;
        },
      );
    } finally {
      _awaited.remove(completer);
    }
  }

  /// Replaced by a newer connection to the same device: closing this one must
  /// not report the device gone, or it takes the new one down with it.
  bool _superseded = false;

  /// This device's chat ids the peer is following. Only subscribers get
  /// record and state pushes.
  final subscriptions = <String>{};

  /// The sub-agent transcripts the peer is following, as (chatId, callId).
  /// Only these get a running sub-agent's appends.
  final subAgentFollows = <(String, String)>{};

  /// This device's projects the peer has open, null for the default one.
  final projectSubscriptions = <String?>{};

  StreamSubscription<Map<String, dynamic>>? pump;

  /// Handlers await disk I/O, so messages are chained through this to keep
  /// their arrival order — a snapshot must land before the appends that
  /// follow it.
  Future<void> _queue = Future.value();

  void enqueue(SyncMessage message) {
    if (isClosed) return;
    _queue = _queue
        .then((_) => handle?.call(message))
        .catchError(
          (Object error) =>
              logFailure("sync", "handling a message from $deviceId", error),
        );
  }

  /// Set once the peer exists; reads the hub's dispatcher.
  void Function(SyncMessage message)? handle;

  /// A send that throws is a connection that has gone. Dropping the peer is
  /// the only thing to do with that, and letting the error out instead turns
  /// one vanishing mid-broadcast into an unhandled exception in whichever
  /// loop happened to be writing to it.
  Future<void> send(SyncMessage message) async {
    if (isClosed) return;
    try {
      await channel.sendJson(message.toJson());
    } catch (error) {
      // A transport that refused the frame, which is silent otherwise: the
      // peer simply goes away.
      logFailure("sync", "send to $deviceId failed", error);
      await close();
    }
  }

  /// Says the user here disconnected, so the other device does not dial
  /// straight back, and closes. The other end closes on reading it; closing
  /// this one at once would lose a message still on its way out.
  Future<void> hangUp() async {
    await send(const SyncMessage.disconnect())
        .then((_) => _gone.future)
        .timeout(const Duration(seconds: 1), onTimeout: () {});
    await close();
  }

  /// Completes once the peer is reported gone, whoever closed it first.
  Future<void> close() {
    if (!isClosed) _gone.complete(_close());
    return _gone.future;
  }

  Future<void> _close() async {
    for (final completer in _awaited) {
      if (!completer.isCompleted) completer.complete(null);
    }
    await pump?.cancel();
    await channel.close();
    if (!_superseded) _onClose();
  }
}

/// Who is connected, and what this device is serving them.
///
/// The piece both halves of sync stand on: [SyncPairing] puts a peer here,
/// and everything [SyncHub] does with a chat reads or writes through one. It
/// owns the connections and the status the Sync page draws, and nothing else.
class SyncPeers {
  SyncPeers(this._registry);

  final DeviceRegistry _registry;
  final _live = <String, LivePeer>{};

  /// Every paired device and whether it is reachable. Not only the connected
  /// ones: [publish] seeds the registry's at startup, so the page has a list
  /// from the first frame.
  final states = ValueNotifier<Map<String, PeerState>>({});

  /// Chats of this device that some peer is watching. The serving side keeps
  /// a controller open per entry, which is what makes a turn's progress
  /// visible at the other end.
  final servedChats = ValueNotifier<Set<String>>(const {});
  final servedProjects = ValueNotifier<Set<String?>>(const {});

  Timer? _pingTimer;

  Iterable<LivePeer> get live => _live.values;

  bool get isEmpty => _live.isEmpty;

  LivePeer? operator [](String deviceId) => _live[deviceId];

  bool hasLive(String? deviceId) => _live.containsKey(deviceId);

  void adopt(LivePeer peer) {
    final old = _live[peer.deviceId];
    if (old != null) unawaited((old.._superseded = true).close());
    _live[peer.deviceId] = peer;
  }

  LivePeer? remove(String deviceId) => _live.remove(deviceId);

  /// To every peer following [chatId], so an arm carrying a chat's contents
  /// cannot forget the subscription check. What reaches everyone instead — a
  /// deletion, the chat list — loops [live] itself and says so there.
  void toSubscribers(String chatId, SyncMessage message) {
    for (final peer in _live.values) {
      if (peer.subscriptions.contains(chatId)) unawaited(peer.send(message));
    }
  }

  /// Moves [deviceId]'s status, keeping the name it is listed under where
  /// none is given. A device neither listed nor named is left out.
  void setStatus(
    String deviceId,
    PeerStatus status, {
    String? name,
    String? error,
  }) {
    final existing = states.value[deviceId];
    final called = name ?? existing?.name;
    if (called == null) return;
    final next = {
      ...states.value,
      deviceId: PeerState(
        deviceId: deviceId,
        name: called,
        status: status,
        error: error,
        viaCloud: existing?.viaCloud ?? false,
      ),
    };
    if (!mapEquals(next, states.value)) states.value = next;
  }

  /// What [deviceId] is filed under from now on. Only the name moves: a
  /// rename is the address book's, not the connection's, and a status a
  /// connection earned is not the rename's to touch. The screens that can
  /// move a name read this [PeerState] — the row and the driven line among
  /// them — so the live connection's own snapshot needs no writer here.
  void renamed(String deviceId, String name) {
    final existing = states.value[deviceId];
    if (existing == null) return;
    setStatus(deviceId, existing.status, name: name, error: existing.error);
  }

  void forget(String deviceId) =>
      states.value = {...states.value}..remove(deviceId);

  Future<void> refresh() async => publish(await _registry.list());

  /// Fills in the paired-but-not-connected. Only gaps, and how each was
  /// paired: a device that is online here must not be demoted by a registry
  /// read.
  void publish(List<PairedDevice> devices) {
    final next = {...states.value};
    for (final device in devices) {
      final listed = next[device.id];
      if (listed == null) {
        next[device.id] = PeerState(
          deviceId: device.id,
          name: device.name,
          status: PeerStatus.offline,
          viaCloud: device.viaCloud,
        );
      } else if (listed.viaCloud != device.viaCloud) {
        next[device.id] = listed.copyWith(viaCloud: device.viaCloud);
      }
    }
    if (!mapEquals(next, states.value)) states.value = next;
  }

  void refreshServed() {
    final served = {for (final peer in _live.values) ...peer.subscriptions};
    if (!setEquals(served, servedChats.value)) servedChats.value = served;
    final projects = {
      for (final peer in _live.values) ...peer.projectSubscriptions,
    };
    if (!setEquals(projects, servedProjects.value)) {
      servedProjects.value = projects;
    }
  }

  /// A ping every five seconds; fifteen without an answer is a connection
  /// that has gone whether or not the transport says so. The one check for
  /// both ways a peer goes: its process killed, which sends no close, and its
  /// app stuck while WebRTC's own threads still answer ICE. Closing it is what
  /// stops ICE probing the dead paths.
  void watchLiveness() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final cutoff = DateTime.now().subtract(const Duration(seconds: 15));
      for (final peer in _live.values.toList()) {
        if (peer.channel.lastFrame.isBefore(cutoff)) {
          unawaited(peer.close());
          continue;
        }
        unawaited(peer.send(const SyncMessage.ping()));
      }
    });
  }

  Future<void> dispose() async {
    _pingTimer?.cancel();
    // Over a copy: closing a peer takes it back out of the map.
    for (final peer in _live.values.toList()) {
      await peer.close();
    }
    _live.clear();
    servedChats.value = const {};
    servedProjects.value = const {};
  }
}
