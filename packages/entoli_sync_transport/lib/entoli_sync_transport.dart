import "dart:async";
import "dart:typed_data";

import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:flutter_webrtc/flutter_webrtc.dart" as webrtc;

/// A WebRTC peer connection reduced to what a data channel needs: negotiate
/// SDP out-of-band (the signaling layer's business), wait for the channel,
/// then behave as a [ByteChannel].
///
/// Negotiation is trickle-less — the local description is only handed over
/// once gathering has finished — which costs a second or two and buys a
/// single blob per side, which is how the LAN and relay routes each carry it
/// in one message.
class RtcLink implements PeerLink {
  RtcLink._(this._pc);

  final webrtc.RTCPeerConnection _pc;
  final _ready = Completer<ByteRtcChannel>();
  var _closed = false;

  /// Creates the connection over [iceServers], STUN and TURN as pairing
  /// builds them. A [PeerLinkFactory].
  static Future<PeerLink> create({
    required List<Map<String, Object>> iceServers,
  }) async {
    final pc = await webrtc.createPeerConnection({
      "iceServers": iceServers,
      "sdpSemantics": "unified-plan",
    });
    return RtcLink._(pc);
  }

  @override
  Future<String> offer() async {
    final channel = await _pc.createDataChannel(
      "entoli",
      webrtc.RTCDataChannelInit()
        ..ordered = true
        ..binaryType = "binary",
    );
    _watch(channel);
    return _localDescription(() => _pc.createOffer({}));
  }

  @override
  Future<String> answer(String remoteSdp) async {
    await _pc.setRemoteDescription(
      webrtc.RTCSessionDescription(remoteSdp, "offer"),
    );
    _pc.onDataChannel = (channel) => _watch(channel);
    return _localDescription(() => _pc.createAnswer({}));
  }

  @override
  Future<void> acceptAnswer(String remoteSdp) async {
    await _pc.setRemoteDescription(
      webrtc.RTCSessionDescription(remoteSdp, "answer"),
    );
  }

  Future<String> _localDescription(
    Future<webrtc.RTCSessionDescription> Function() make,
  ) async {
    final description = await make();
    await _pc.setLocalDescription(description);
    final gathering = Completer<void>();
    void onState(webrtc.RTCIceGatheringState state) {
      if (state == webrtc.RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathering.isCompleted) {
        gathering.complete();
      }
    }

    _pc.onIceGatheringState = onState;
    // Gathering usually finishes in well under a second on a LAN; the timer
    // is for networks where a candidate never resolves and waiting forever is
    // the one outcome worse than an address that would have worked.
    await gathering.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () {},
    );
    _pc.onIceGatheringState = null;
    final local = await _pc.getLocalDescription();
    return local?.sdp ?? description.sdp ?? "";
  }

  void _watch(webrtc.RTCDataChannel channel) {
    if (!_ready.isCompleted) {
      _ready.complete(ByteRtcChannel(channel, _dispose));
    }
  }

  @override
  Future<ByteChannel> open({Duration timeout = const Duration(seconds: 30)}) =>
      _ready.future.timeout(timeout);

  @override
  Future<void> close() => _dispose();

  Future<void> _dispose() async {
    if (_closed) return;
    _closed = true;
    try {
      await _pc.close();
    } catch (_) {}
  }
}

/// [ByteChannel] over an open RTCDataChannel. SCTP preserves message
/// boundaries, so one send is exactly one receive.
class ByteRtcChannel implements ByteChannel {
  ByteRtcChannel(this._channel, this._onClose) {
    _subscription = _channel.messageStream.listen(
      (message) {
        if (!message.isBinary) return;
        _controller.add(message.binary);
      },
      onError: _controller.addError,
      onDone: () {
        _controller.close();
      },
    );
  }

  final webrtc.RTCDataChannel _channel;
  final Future<void> Function() _onClose;
  late final StreamSubscription<dynamic> _subscription;
  // Single-subscription, so bytes that arrive before the reader is attached
  // are held rather than dropped. See [ByteChannel.incoming].
  final _controller = StreamController<Uint8List>();

  @override
  Stream<Uint8List> get incoming => _controller.stream;

  // libwebrtc closes a channel holding 16 MB it has yet to send.
  static const _mostBuffered = 4 * 1024 * 1024;
  static const _checkedEvery = 1024 * 1024;
  var _unchecked = 0;
  var _closed = false;

  @override
  Future<void> send(Uint8List bytes) async {
    _unchecked += bytes.length;
    if (_unchecked >= _checkedEvery) {
      _unchecked = 0;
      while (await _channel.getBufferedAmount() > _mostBuffered) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (_closed) throw StateError("data channel closed");
      }
    }
    await _channel.send(webrtc.RTCDataChannelMessage.fromBinary(bytes));
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _subscription.cancel();
    try {
      await _channel.close();
    } catch (_) {}
    await _onClose();
  }
}
