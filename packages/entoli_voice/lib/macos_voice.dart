import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";

import "android_voice.dart";

/// Voice mode on macOS: Apple's own engines — on-device `SFSpeechRecognizer`
/// and `AVSpeechSynthesizer` — beside the sherpa catalog the other desktops
/// run, in [AndroidVoice]'s shape routed per half, so a system recognizer with
/// a downloaded voice works and the reverse. Recognition is asked on-device
/// only, as on iOS: a language the Mac cannot hear without Apple's servers is
/// not offered.
class MacosVoice extends AndroidVoice {
  MacosVoice(super.store, super.cacheDir, super.process);

  @override
  bool get hasEngineInstalls => false;

  @override
  ({String recognition, String speech}) get nativePicks =>
      (recognition: macosRecognition.id, speech: macosSpeech.id);

  /// The on-device intersection, as on iOS, and as slow to sweep.
  @override
  Future<List<VoiceLanguage>> systemLanguages() => nativeLanguages(
    timeout: const Duration(seconds: 10),
    failure: "the Mac would not say what it can hear and speak",
  );
}
