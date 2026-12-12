import "dart:async";
import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";

/// Bytes crossing between two devices as runs of chunks, both ways.
class ResourceTransfers {
  /// In source bytes: the framing would carry any size, but this leaves the
  /// link to other messages between one chunk and the next.
  static const chunkBytes = 32 * 1024;

  final _expected = <String, IncomingResource>{};
  int _ids = 0;

  /// [peer]'s [resource], or null where it has none to give, went away, or
  /// sent more than [maxBytes]. With no [timeout], for as long as the peer is
  /// up. [onProgress] hears how many bytes have arrived so far.
  Future<Uint8List?> fetch(
    LivePeer? peer,
    String chatId,
    String resource, {
    int? maxBytes,
    Duration? timeout,
    void Function(int bytes)? onProgress,
  }) async {
    if (peer == null) return null;
    final id = "r${_ids++}";
    final incoming = expect(
      peer,
      id,
      maxBytes: maxBytes,
      onProgress: onProgress,
    );
    try {
      await peer.send(
        SyncMessage.resourceRequest(id: id, chatId: chatId, resource: resource),
      );
      return await peer.wait(incoming.whole, timeout: timeout);
    } finally {
      forget(id);
    }
  }

  /// The run [peer] is to send under [id], collected until [forget].
  IncomingResource expect(
    LivePeer peer,
    String id, {
    int? maxBytes,
    void Function(int bytes)? onProgress,
  }) => _expected[id] = IncomingResource(
    peer.deviceId,
    maxBytes: maxBytes,
    onProgress: onProgress,
  );

  void forget(String id) => _expected.remove(id);

  /// [bytes] as a run under [id]; none is one empty final chunk.
  /// [onProgress] hears how many are sent so far.
  Future<void> send(
    LivePeer peer,
    String id,
    Uint8List? bytes, {
    void Function(int bytes)? onProgress,
  }) async {
    if (bytes == null || bytes.isEmpty) {
      await peer.send(
        SyncMessage.resourceChunk(id: id, bytesB64: "", done: true),
      );
      return;
    }
    for (var at = 0; at < bytes.length && !peer.isClosed; at += chunkBytes) {
      final end = min(at + chunkBytes, bytes.length);
      await peer.send(
        SyncMessage.resourceChunk(
          id: id,
          // A view rather than a copy: the chunk is encoded straight out of it.
          bytesB64: base64Encode(Uint8List.sublistView(bytes, at, end)),
          done: end == bytes.length,
        ),
      );
      onProgress?.call(end);
    }
  }

  void received(LivePeer peer, SyncResourceChunk chunk) {
    final incoming = _expected[chunk.id];
    if (incoming == null) return;
    // Ids are a counter, so any other peer could name one.
    if (incoming.deviceId != peer.deviceId) {
      logFailure(
        "sync",
        "resource chunk ${chunk.id} from ${peer.deviceId}, not the peer asked",
      );
      return;
    }
    incoming.add(base64Decode(chunk.bytesB64), done: chunk.done);
  }
}

/// One run of chunks, held until the last of it.
class IncomingResource {
  IncomingResource(this.deviceId, {this.maxBytes, this.onProgress});

  final String deviceId;
  final int? maxBytes;
  final void Function(int bytes)? onProgress;

  /// Null where there were no bytes, or more than [maxBytes].
  final whole = Completer<Uint8List?>();

  final _held = BytesBuilder(copy: false);

  void add(Uint8List bytes, {required bool done}) {
    if (whole.isCompleted) return;
    if (maxBytes case final most? when _held.length + bytes.length > most) {
      logFailure("sync", "a resource from $deviceId ran past $most bytes");
      _held.clear();
      whole.complete(null);
      return;
    }
    _held.add(bytes);
    onProgress?.call(_held.length);
    if (!done) return;
    final all = _held.takeBytes();
    whole.complete(all.isEmpty ? null : all);
  }
}
