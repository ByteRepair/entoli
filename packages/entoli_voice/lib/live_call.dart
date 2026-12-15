import "dart:async";
import "dart:io";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart";
import "package:flutter_webrtc/flutter_webrtc.dart" as webrtc;

/// Live calls over WebRTC, which has its own microphone, speaker and echo
/// cancellation.
class WebRtcVoice implements LiveVoice {
  const WebRtcVoice();

  @override
  LiveCall call() => WebRtcCall();
}

/// One peer connection: the microphone's track out, the far side's in, and a
/// data channel for the messages.
class WebRtcCall implements LiveCall {
  webrtc.RTCPeerConnection? _connection;
  webrtc.MediaStream? _devices;
  webrtc.MediaStreamTrack? _heard;
  webrtc.RTCDataChannel? _channel;
  Timer? _metering;

  /// Until [send] reaches the far side, or the call is over without it.
  final _joined = Completer<void>();

  final _messages = StreamController<String>();
  final _microphoneLevel = ValueNotifier(0.0);
  final _speakerLevel = ValueNotifier(0.0);

  var _microphone = false;
  var _speaker = true;
  var _closed = false;

  static const _joinWithin = Duration(seconds: 15);
  static const _meterEvery = Duration(milliseconds: 100);

  @override
  Stream<String> get messages => _messages.stream;

  @override
  ValueListenable<double> get microphoneLevel => _microphoneLevel;

  @override
  ValueListenable<double> get speakerLevel => _speakerLevel;

  @override
  Future<String> offer(String channel) async {
    final devices = await _openMicrophone();
    if (_closed) {
      await devices.dispose();
      throw _over;
    }
    _devices = devices;
    _applyMicrophone();
    if (Platform.isAndroid || Platform.isIOS) {
      // Not the earpiece, which is where the system puts a call.
      await webrtc.Helper.setSpeakerphoneOnButPreferBluetooth();
    }

    final connection = await webrtc.createPeerConnection({
      "sdpSemantics": "unified-plan",
    });
    if (_closed) {
      await connection.dispose();
      throw _over;
    }
    _connection = connection
      ..onConnectionState = _onConnection
      ..onTrack = _onTrack;
    for (final track in devices.getAudioTracks()) {
      await connection.addTrack(track, devices);
    }
    _watch(
      await connection.createDataChannel(
        channel,
        webrtc.RTCDataChannelInit()..ordered = true,
      ),
    );
    final offer = await connection.createOffer({});
    // The addresses found after this are not waited for: the far side answers
    // with its own, and this side reaches out to them.
    await connection.setLocalDescription(offer);
    return offer.sdp!;
  }

  Future<webrtc.MediaStream> _openMicrophone() async {
    try {
      return await webrtc.navigator.mediaDevices.getUserMedia({
        "audio": {
          "echoCancellation": true,
          "noiseSuppression": true,
          "autoGainControl": true,
        },
        "video": false,
      });
    } catch (e) {
      logFailure("voice", "the microphone did not open for a call", e);
      throw StateError("Entoli was not allowed to use the microphone.");
    }
  }

  @override
  Future<void> accept(String answer) async {
    final connection = _connection;
    if (_closed || connection == null) throw _over;
    await connection.setRemoteDescription(
      webrtc.RTCSessionDescription(answer, "answer"),
    );
    await _joined.future.timeout(
      _joinWithin,
      onTimeout: () => throw StateError("The call did not connect."),
    );
    if (_closed) throw _over;
    _metering = Timer.periodic(_meterEvery, (_) => _meter());
  }

  static StateError get _over => StateError("The call is over.");

  void _onConnection(webrtc.RTCPeerConnectionState state) {
    // Disconnected may yet come back; these do not.
    if (state == webrtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
        state == webrtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
      unawaited(close());
    }
  }

  void _onTrack(webrtc.RTCTrackEvent event) {
    if (event.track.kind != "audio") return;
    _heard = event.track;
    _applySpeaker();
  }

  void _watch(webrtc.RTCDataChannel channel) {
    _channel = channel
      ..onMessage = (message) {
        if (!message.isBinary && !_closed) _messages.add(message.text);
      }
      ..onDataChannelState = (state) {
        if (state == webrtc.RTCDataChannelState.RTCDataChannelOpen) {
          if (!_joined.isCompleted) _joined.complete();
        } else if (state == webrtc.RTCDataChannelState.RTCDataChannelClosed) {
          unawaited(close());
        }
      };
  }

  @override
  void send(String message) {
    if (_closed) return;
    unawaited(
      _channel?.send(webrtc.RTCDataChannelMessage(message)).catchError((
        Object e,
      ) {
        if (!_closed) logFailure("voice", "a call's message was not sent", e);
      }),
    );
  }

  @override
  void setMicrophone(bool on) {
    _microphone = on;
    _applyMicrophone();
  }

  @override
  void setSpeaker(bool on) {
    _speaker = on;
    _applySpeaker();
  }

  /// A track that is off goes on being sent, as silence, and what it would
  /// have carried is gone.
  void _applyMicrophone() {
    for (final track in _devices?.getAudioTracks() ?? const []) {
      _turn(track, _microphone);
    }
  }

  void _applySpeaker() {
    if (_heard case final heard?) _turn(heard, _speaker);
  }

  static void _turn(webrtc.MediaStreamTrack track, bool on) {
    if (track.enabled != on) track.enabled = on;
  }

  var _reading = false;

  /// Both levels, out of the connection's own statistics. The microphone's is
  /// nothing while it is off, whatever the device hears.
  Future<void> _meter() async {
    final connection = _connection;
    if (_reading || _closed || connection == null) return;
    _reading = true;
    try {
      for (final report in await connection.getStats()) {
        if (_closed) return;
        if (report.values["audioLevel"] case final num level) {
          switch (report.type) {
            case "media-source":
              _microphoneLevel.value = _microphone ? _shown(level) : 0;
            case "inbound-rtp":
              _speakerLevel.value = _speaker ? _shown(level) : 0;
          }
        }
      }
    } catch (e) {
      if (_closed) return;
      logFailure("voice", "a call's levels were not read", e);
      _metering?.cancel();
    } finally {
      _reading = false;
    }
  }

  /// The statistics are linear and speech sits low in them, so it is drawn out
  /// to fill the voiceprint; rounded, so a steady room wakes nobody.
  static double _shown(num level) =>
      ((level * 4).clamp(0.0, 1.0) * 100).round() / 100;

  Future<void>? _closing;

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _metering?.cancel();
    if (!_joined.isCompleted) _joined.complete();
    unawaited(_messages.close());
    _microphoneLevel.value = 0;
    _speakerLevel.value = 0;
    // The microphone first: it is what the user sees still open.
    for (final letGo in [
      for (final track in _devices?.getTracks() ?? const []) track.stop,
      ?_devices?.dispose,
      ?_channel?.close,
      ?_connection?.close,
      ?_connection?.dispose,
    ]) {
      try {
        await letGo();
      } catch (e) {
        logFailure("voice", "a call did not close cleanly", e);
      }
    }
  }
}
