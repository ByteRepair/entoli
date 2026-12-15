import "package:audioplayers/audioplayers.dart";
import "package:entoli_core/model/voice.dart";
import "package:record/record.dart";

import "voice_channel.dart";

/// Android's calling mode, put on for a live conversation: what its echo
/// canceller is made for. The mode and the route are the phone's rather than a
/// plugin's, and `record` and `audioplayers` would each set them their own way,
/// so `VoiceChannel.kt` is the one that does. See "Being spoken over" in
/// AGENTS.md.
class AndroidCall {
  /// How speech is played on one, so that it goes out where the canceller
  /// listens. The mode is named too because the plugin sets it either way.
  static final audio = AudioContext(
    android: const AudioContextAndroid(
      audioMode: AndroidAudioMode.inCommunication,
      usageType: AndroidUsageType.voiceCommunication,
      contentType: AndroidContentType.speech,
    ),
  );

  /// The source a phone cancels echo on. The mode and the route are the
  /// call's, and the focus the speaker's: with `record` asking for it too, the
  /// reply would pause the microphone it is to be spoken over through.
  static RecordConfig microphone({required int sampleRate}) => RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: sampleRate,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
    autoGain: true,
    audioInterruption: AudioInterruptionMode.none,
    androidConfig: const AndroidRecordConfig(
      audioSource: AndroidAudioSource.voiceCommunication,
      manageBluetooth: false,
    ),
  );

  /// Whether this phone has an echo canceller to give an app.
  static Future<bool> available() async {
    try {
      return await voiceChannel.invokeMethod<bool>("cancelsEcho") ?? false;
    } catch (e) {
      voiceFailed("the phone would not say whether it cancels echo: $e");
      return false;
    }
  }

  var _placed = false;

  /// After every player is made, each of which sets the route as it is.
  Future<void> place() async {
    try {
      await voiceChannel.invokeMethod<void>("startCall");
      _placed = true;
    } catch (e) {
      voiceFailed("calling mode did not start: $e");
    }
  }

  /// Whether the echo is being cancelled.
  bool get isPlaced => _placed;

  Future<void> end() async {
    _placed = false;
    try {
      await voiceChannel.invokeMethod<void>("endCall");
    } catch (e) {
      voiceFailed("calling mode did not end: $e");
    }
  }
}
