import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";

/// Requests sent to a peer that wait for the answer carrying their id.
class PeerRequests {
  static const answerTime = Duration(seconds: 30);

  final _waiting = <_Waiter>[];
  var _seq = 0;

  void heard(LivePeer peer, SyncMessage message) {
    for (final waiter in [..._waiting]) {
      if (waiter.peerId == peer.deviceId &&
          !waiter.done.isCompleted &&
          waiter.matches(message)) {
        waiter.done.complete(message);
      }
    }
  }

  /// A request built with its id, and the answer whose id [answers] reads;
  /// null where [peer] is away or none came. With no [timeout], waits as long
  /// as the peer is up.
  Future<T?> ask<T extends SyncMessage>(
    LivePeer? peer,
    String about,
    SyncMessage Function(String requestId) request,
    String? Function(SyncMessage) answers, {
    Duration? timeout = answerTime,
  }) async {
    final id = "q${_seq++}";
    final message = request(id);
    if (peer == null) {
      logFailure(
        "sync",
        "${message.runtimeType} for $about: home device is offline",
      );
      return null;
    }
    final waiter = _Waiter(peer.deviceId, (m) => answers(m) == id);
    _waiting.add(waiter);
    try {
      await peer.send(message);
      final answer = await peer.wait(
        waiter.done,
        timeout: timeout,
        onTimeout: () =>
            logFailure("sync", "${message.runtimeType} for $about: no answer"),
      );
      return answer as T?;
    } finally {
      _waiting.remove(waiter);
    }
  }

  /// A request built with its id, and the [SyncReply] that answers it.
  Future<SyncReply?> reply(
    LivePeer? peer,
    String about,
    SyncMessage Function(String requestId) request,
  ) async {
    final reply = await ask<SyncReply>(
      peer,
      about,
      request,
      (m) => m is SyncReply ? m.requestId : null,
    );
    if (reply case SyncReply(ok: false, :final reason?)) {
      logFailure("sync", "$about: refused: $reason");
    } else if (reply case SyncReply(ok: false)) {
      logFailure("sync", "$about: refused");
    }
    return reply;
  }
}

class _Waiter {
  _Waiter(this.peerId, this.matches);

  final String peerId;
  final bool Function(SyncMessage) matches;
  final done = Completer<SyncMessage?>();
}
