import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";

/// Messages sent to a peer that wait for the one answering them: a request's
/// [SyncReply], or the echo a write causes.
class PeerRequests {
  static const answerTime = Duration(seconds: 30);

  final _waiting = <_Waiter>[];
  var _seq = 0;

  /// [message] arrived from [peer]: whoever waits on it has it.
  void heard(LivePeer peer, SyncMessage message) {
    for (final waiter in [..._waiting]) {
      if (waiter.peerId == peer.deviceId &&
          !waiter.done.isCompleted &&
          waiter.matches(message)) {
        waiter.done.complete(message);
      }
    }
  }

  /// Sends [message] and waits for the one [echo] matches; null where [peer]
  /// is away or none came. With no [timeout], waits as long as the peer is up.
  Future<SyncMessage?> send(
    LivePeer? peer,
    String about,
    SyncMessage message,
    bool Function(SyncMessage) echo, {
    Duration? timeout = answerTime,
  }) async {
    if (peer == null) {
      logFailure(
        "sync",
        "${message.runtimeType} for $about: home device is offline",
      );
      return null;
    }
    final waiter = _Waiter(peer.deviceId, echo);
    _waiting.add(waiter);
    try {
      await peer.send(message);
      return await peer.wait(
        waiter.done,
        timeout: timeout,
        onTimeout: () =>
            logFailure("sync", "${message.runtimeType} for $about: no answer"),
      );
    } finally {
      _waiting.remove(waiter);
    }
  }

  /// A request built with its id, and the answer whose id [answers] reads.
  Future<T?> ask<T extends SyncMessage>(
    LivePeer? peer,
    String about,
    SyncMessage Function(String requestId) request,
    String? Function(SyncMessage) answers, {
    Duration? timeout = answerTime,
  }) async {
    final id = "q${_seq++}";
    final answer = await send(
      peer,
      about,
      request(id),
      (m) => answers(m) == id,
      timeout: timeout,
    );
    return answer as T?;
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
    if (reply case SyncReply(ok: false)) logFailure("sync", "$about: refused");
    return reply;
  }
}

class _Waiter {
  _Waiter(this.peerId, this.matches);

  final String peerId;
  final bool Function(SyncMessage) matches;
  final done = Completer<SyncMessage?>();
}
