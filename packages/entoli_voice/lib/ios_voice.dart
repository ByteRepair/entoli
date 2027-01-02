import "package:entoli_core/model/voice_model.dart";

import "android_voice.dart";

/// Voice mode on iOS: Apple's own engines — on-device `SFSpeechRecognizer`
/// and `AVSpeechSynthesizer` — beside the sherpa catalog and MLX's models,
/// routed per half as on macOS. Recognition is asked on-device only: a
/// language the phone cannot hear without Apple's servers is not offered.
class IosVoice extends AndroidVoice {
  IosVoice(super.store, super.cacheDir, super.process, {super.mlx});

  @override
  bool get hasEngineInstalls => false;

  @override
  ({String recognition, String speech}) get nativePicks =>
      (recognition: iosRecognition.id, speech: iosSpeech.id);

  /// The on-device intersection, the narrower and slower answer than
  /// Android's: the sweep is a recognizer per supported locale.
  @override
  Future<List<VoiceLanguage>> systemLanguages() => nativeLanguages(
    timeout: const Duration(seconds: 10),
    failure: "the device would not say what it can hear and speak",
  );
}
