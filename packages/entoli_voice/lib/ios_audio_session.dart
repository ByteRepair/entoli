import "package:audioplayers/audioplayers.dart";
import "package:record/record.dart";

/// iOS has one audio session, set by three owners: Apple's recognizer
/// (`VoiceChannel.swift`), `record` and `audioplayers`. Each sets it as it
/// starts, so all three ask for this same category and options, or one
/// switches it under another: `audioplayers`' default, `.playback`, turns the
/// microphone off, and `.playAndRecord` without `defaultToSpeaker` plays
/// through the earpiece. Keep in step with `VoiceChannel.swift`'s `recognize`.
abstract final class IosAudioSession {
  static const recordConfig = IosRecordConfig(
    categoryOptions: [
      IosAudioCategoryOption.duckOthers,
      IosAudioCategoryOption.defaultToSpeaker,
      IosAudioCategoryOption.allowBluetooth,
    ],
  );

  static final playerContext = AudioContext(
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playAndRecord,
      options: const {
        AVAudioSessionOptions.duckOthers,
        AVAudioSessionOptions.defaultToSpeaker,
        AVAudioSessionOptions.allowBluetooth,
      },
    ),
  );
}
