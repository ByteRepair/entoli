import "dart:async";
import "dart:io";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart";
import "package:flutter_webrtc/flutter_webrtc.dart" as webrtc;

import "live_audio.dart";

/// A live voice on this device: a call over WebRTC, which brings its own
/// microphone, speaker and echo cancellation on every platform, or the
/// microphone and the speaker as samples.
class DeviceLiveVoice implements LiveVoice {
  const DeviceLiveVoice();

  @override
  LiveCall call() => WebRtcCall();

  @override
  LiveAudio audio() => DeviceLiveAudio();
}

/// One peer connection: the microphone's track out, the service's voice in,
/// which the platform plays by itself, and a data channel for the text.
class WebRtcCall implements LiveCall {
  webrtc.RTCPeerConnection? _connection;
  webrtc.MediaStream? _microphone;
  webrtc.RTCDataChannel? _channel;
  Timer? _metering;

  /// Until the text channel is open, or the call is over without it.
  final _joined = Completer<void>();
  final _messages = StreamController<String>();
  final _level = ValueNotifier(0.0);

  var _open = false;
  var _closed = false;

  static const _joinWithin = Duration(seconds: 15);
  static const _meterEvery = Duration(milliseconds: 100);

  @override
  Stream<String> get messages => _messages.stream;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<String> offer(String channel) async {
    final microphone = _microphone = await _openMicrophone();
    setMicrophone(false);
    if (Platform.isAndroid || Platform.isIOS) {
      // Not the earpiece, which is where the system puts a call.
      await webrtc.Helper.setSpeakerphoneOnButPreferBluetooth();
    }
    final connection = _connection = await webrtc.createPeerConnection({
      "sdpSemantics": "unified-plan",
    });
    connection.onConnectionState = (state) {
      // Disconnected may yet come back; these do not.
      if (state == webrtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == webrtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        unawaited(close());
      }
    };
    for (final track in microphone.getAudioTracks()) {
      await connection.addTrack(track, microphone);
    }
    _channel =
        await connection.createDataChannel(channel, webrtc.RTCDataChannelInit())
          ..onMessage = (message) {
            if (!message.isBinary && !_closed) _messages.add(message.text);
          }
          ..onDataChannelState = (state) {
            if (state == webrtc.RTCDataChannelState.RTCDataChannelOpen) {
              if (!_joined.isCompleted) _joined.complete();
            } else if (state ==
                webrtc.RTCDataChannelState.RTCDataChannelClosed) {
              unawaited(close());
            }
          };
    final offer = await connection.createOffer({});
    await connection.setLocalDescription(offer);
    // Closed while it opened: what was opened since is let go here, the
    // close having found nothing to.
    if (_closed) {
      await _letGo();
      throw _over;
    }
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
    _metering = Timer.periodic(_meterEvery, (_) => unawaited(_meter()));
  }

  static StateError get _over => StateError("The call is over.");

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

  /// A track that is off goes on being sent, as silence.
  @override
  void setMicrophone(bool on) {
    _open = on;
    for (final track in _microphone?.getAudioTracks() ?? const []) {
      track.enabled = on;
    }
    if (!on) _level.value = 0;
  }

  var _reading = false;

  /// The microphone's level, out of the connection's own statistics.
  Future<void> _meter() async {
    final connection = _connection;
    if (_reading || _closed || !_open || connection == null) return;
    _reading = true;
    try {
      final track = _microphone?.getAudioTracks().firstOrNull;
      for (final report in await connection.getStats(track)) {
        if (report.type != "media-source") continue;
        if (report.values["audioLevel"] case final num level when _open) {
          // Linear, and speech sits low in it.
          _level.value = (level * 4).clamp(0.0, 1.0).toDouble();
        }
      }
    } catch (e) {
      if (_closed) return;
      logFailure("voice", "a call's level was not read", e);
      _metering?.cancel();
    } finally {
      _reading = false;
    }
  }

  Future<void>? _closing;

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _metering?.cancel();
    if (!_joined.isCompleted) _joined.complete();
    unawaited(_messages.close());
    _level.value = 0;
    await _letGo();
  }

  /// The microphone first: it is what the user sees still open.
  Future<void> _letGo() async {
    for (final letGo in [
      for (final track in _microphone?.getTracks() ?? const []) track.stop,
      ?_microphone?.dispose,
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
