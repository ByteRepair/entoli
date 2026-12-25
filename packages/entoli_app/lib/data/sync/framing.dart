import "dart:async";
import "dart:collection";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:sodium/sodium.dart";

import "handshake.dart" show ChannelKeys, Handshake;

/// An encrypted [ByteChannel] over libsodium's `crypto_secretstream`.
///
/// One secretstream runs each way, from the keys the [Handshake] derived. Its
/// first message on the wire is the 24-byte header of that direction; every
/// message after it is one secretstream cipher message — the nonce, the
/// counter and the AEAD tag are the library's own, and the 64-bit counter
/// inside makes a rekey unnecessary for any lifetime a connection has.
///
/// A message past [pieceBytes] goes as consecutive messages, [continued] set
/// in the leading byte of every piece but the last: a data channel refuses a
/// message past its negotiated maximum, and nothing above this should have to
/// know what that is. That leading byte ([typeControl], [typeBinary] and the
/// bit) is inside the encrypted plaintext, so it is authenticated with the
/// piece and cannot be changed or spliced.
final class SecureChannel implements ByteChannel {
  SecureChannel._(this._raw, this._reader, this._keys, this._sodium) {
    _sendStream = _sodium.crypto.secretStream.pushEx(
      messageStream: _sendInput.stream,
      key: _keys.send,
    );
    _sendSub = _sendStream.listen(
      _onCipher,
      onError: (Object error, StackTrace stack) => _onSendFailed(error, stack),
    );
    _recvStream = _sodium.crypto.secretStream
        .createPullEx(_keys.recv, requireFinalized: false)
        .bind(_recvInput.stream);
    _recvSub = _recvStream.listen(
      _onPlain,
      onError: (Object error, StackTrace stack) =>
          _onReceiveFailed(error, stack),
      onDone: () {
        if (!_closed && !_controller.isClosed) unawaited(_controller.close());
      },
    );
  }

  static const typeControl = 0;
  static const typeBinary = 1;
  static const continued = 0x80;

  /// Under the smallest maximum a peer negotiates (64KB), header and MAC
  /// included.
  static const pieceBytes = 48 * 1024;

  final ByteChannel _raw;
  final ChannelReader _reader;
  final ChannelKeys _keys;
  final Sodium _sodium;

  late final SecretExStream<SecretStreamCipherMessage> _sendStream;
  late final SecretExStream<SecretStreamPlainMessage> _recvStream;
  late final StreamSubscription<SecretStreamCipherMessage> _sendSub;
  late final StreamSubscription<SecretStreamPlainMessage> _recvSub;

  final _sendInput = StreamController<SecretStreamPlainMessage>();
  final _recvInput = StreamController<SecretStreamCipherMessage>();

  /// One completer per plaintext handed to the push stream, completed when
  /// its cipher message has left the raw channel.
  final _sendQueue = Queue<Completer<void>>();

  /// The stream this class exposes. Deliberately *not* a broadcast one: a
  /// broadcast controller drops what it is given while nobody is listening,
  /// and the peer starts sending the moment the handshake is done — long
  /// before this side has finished asking a human whether the codes match.
  /// Single-subscription buffers instead, which is what makes "attach the
  /// reader whenever you are ready" true rather than a rule to remember.
  final _controller = StreamController<Uint8List>();

  @override
  Stream<Uint8List> get incoming => _controller.stream;

  bool _closed = false;
  bool _rawClosed = false;
  bool _headerSent = false;

  /// Callers do not wait for each other: a turn publishes what it is doing
  /// while the records it wrote are still going out. The producers are
  /// chained here so their plaintexts reach the push stream in order; the
  /// cipher messages are sent in the order the push stream emits them.
  Future<void> _producing = Future.value();
  Future<void> _sending = Future.value();

  /// Runs the handshake over [raw] and returns the channel above it. The raw
  /// channel must not be read or written by anyone else from here on.
  static Future<SecureChannel> open(
    ByteChannel raw, {
    required Handshake handshake,
    required bool initiator,
  }) async {
    // One reader for the channel's whole life, handed through the handshake
    // rather than cancelled and replaced after it — the gap between those two
    // is one the peer's first framed message falls into.
    final reader = ChannelReader(raw);
    try {
      final keys = await handshake.run(
        raw,
        initiator: initiator,
        reader: reader,
      );
      return SecureChannel._(raw, reader, keys, handshake.crypto.sodium);
    } catch (_) {
      await reader.cancel();
      rethrow;
    }
  }

  @override
  Future<void> send(Uint8List bytes) => _dispatch(typeControl, bytes);

  /// Binary payloads ride their own type so a control message can never be
  /// mistaken for one.
  Future<void> sendBinary(Uint8List bytes) => _dispatch(typeBinary, bytes);

  /// [type] and the piece go inside the encrypted message; the continued bit
  /// is set on every piece but the last.
  Future<void> _dispatch(int type, Uint8List payload) {
    if (_closed) throw StateError("secure channel closed");
    final produced = _producing.then((_) async {
      var at = 0;
      do {
        final end = payload.length - at > pieceBytes
            ? at + pieceBytes
            : payload.length;
        final more = end < payload.length;
        final piece = Uint8List(end - at + 1);
        piece[0] = more ? type | continued : type;
        piece.setRange(1, piece.length, payload, at);
        await _seal(piece);
        at = end;
      } while (at < payload.length);
    });
    // The chain carries on after a failure; the caller still sees its own.
    _producing = produced.catchError((_) {});
    return produced;
  }

  Future<void> _seal(Uint8List plain) {
    final done = Completer<void>();
    _sendQueue.add(done);
    _sendInput.add(SecretStreamPlainMessage(plain));
    return done.future;
  }

  /// A cipher message from the push stream: the header first, then one per
  /// plaintext handed to [_seal], in the same order.
  void _onCipher(SecretStreamCipherMessage cipher) {
    final frame = cipher.message;
    if (!_headerSent) {
      _headerSent = true;
      _sendFrame(frame, null);
      return;
    }
    _sendFrame(frame, _sendQueue.isEmpty ? null : _sendQueue.removeFirst());
  }

  void _sendFrame(Uint8List frame, Completer<void>? done) {
    if (_rawClosed) {
      done?.completeError(StateError("secure channel closed"));
      return;
    }
    final sent = _sending.then((_) => _raw.send(frame));
    _sending = sent.catchError((_) {});
    if (done == null) {
      unawaited(sent.then<void>((_) {}, onError: (_, _) {}));
    } else {
      unawaited(sent.then((_) => done.complete(), onError: done.completeError));
    }
  }

  /// Starts decrypting incoming frames into [incoming]. Call once; frames
  /// arriving before this are buffered by the transport's reader and drained
  /// here.
  void listen() {
    unawaited(() async {
      while (!_closed) {
        Uint8List frame;
        try {
          frame = await _reader.next();
          lastFrame = DateTime.now();
        } on ChannelClosedException {
          break;
        } catch (error) {
          if (_closed) break;
          _controller.addError(error);
          break;
        }
        if (_closed) break;
        if (!_recvInput.isClosed) {
          _recvInput.add(SecretStreamCipherMessage(frame));
        }
      }
      if (!_closed && !_recvInput.isClosed) unawaited(_recvInput.close());
    }());
  }

  void _onPlain(SecretStreamPlainMessage plain) {
    final bytes = plain.message;
    // The empty final message a closing push stream sends, or a peer that
    // only had a header to give.
    if (bytes.isEmpty) return;
    final piece = Uint8List.sublistView(bytes, 1);
    _pieces.add(piece);
    if (bytes[0] & continued == 0 && !_closed) {
      _controller.add(_pieces.takeBytes());
    }
  }

  final _pieces = BytesBuilder(copy: false);

  /// When the last frame arrived, a piece of a message included: what the
  /// liveness check reads, since a message that takes longer than its cutoff
  /// to arrive whole is a link that is working.
  DateTime lastFrame = DateTime.now();

  void _onSendFailed(Object error, StackTrace stack) {
    logFailure("sync", "a frame could not be sealed", error);
    _fail(error);
  }

  void _onReceiveFailed(Object error, StackTrace stack) {
    if (_closed) return;
    logFailure("sync", "a frame failed authentication", error);
    _fail(const FrameAuthenticationException());
  }

  void _fail(Object error) {
    if (_closed) return;
    _closed = true;
    _drainSendQueue(error);
    if (!_controller.isClosed) {
      _controller.addError(error);
      unawaited(_controller.close());
    }
    _rawClosed = true;
    unawaited(_raw.close());
  }

  void _drainSendQueue(Object error) {
    while (_sendQueue.isNotEmpty) {
      final done = _sendQueue.removeFirst();
      if (!done.isCompleted) done.completeError(error);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Closing the push stream sends its final empty message; let what was
    // already queued go out, then take the channel down.
    _drainSendQueue(StateError("secure channel closed"));
    unawaited(_sendInput.close());
    try {
      await _producing.timeout(const Duration(seconds: 2));
      await _sending.timeout(const Duration(seconds: 2));
    } catch (_) {}
    // Not awaited: closing a single-subscription controller nobody ever
    // listened to does not complete until something does, and a channel torn
    // down before its reader was attached — a refused pairing — is exactly
    // that. The raw channel below has to be closed either way.
    unawaited(_controller.close());
    await _recvSub.cancel();
    await _sendSub.cancel();
    await _recvInput.close();
    _keys.dispose();
    _rawClosed = true;
    await _raw.close();
  }
}

class FrameAuthenticationException implements Exception {
  const FrameAuthenticationException();

  @override
  String toString() => "a frame failed authentication";
}

class FrameFormatException implements Exception {
  const FrameFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// JSON helpers over a [SecureChannel]'s control type. Everything the two
/// hubs say to each other goes through here.
extension SecureJson on SecureChannel {
  Future<void> sendJson(Map<String, Object?> json) =>
      send(utf8.encode(jsonEncode(json)));

  Stream<Map<String, dynamic>> get jsonIncoming => incoming.map(
    (bytes) => jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
}
