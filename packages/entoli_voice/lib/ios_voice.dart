import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";

import "android_voice.dart";
import "remote_speaker.dart";
import "voice_strategies.dart";

/// Voice mode on iOS: Apple's own engines, on-device only, so nothing said
/// leaves the device. There is no sherpa here and nothing is downloaded, which
/// is why a pick naming a downloaded model is a settings file carried from
/// another platform.
class IosVoice extends Voice {
  const IosVoice();

  @override
  bool get hasModelCatalog => false;

  @override
  ({String recognition, String speech}) get nativePicks =>
      (recognition: iosRecognition.id, speech: iosSpeech.id);

  @override
  Future<NativeVoiceEngines> systemEngines() => probeNativeEngines();

  /// What Apple's engines can hear and speak **on-device**, the narrower and
  /// slower answer than Android's, hence the longer wait: the sweep is a
  /// recognizer per supported locale.
  @override
  Future<List<VoiceLanguage>> systemLanguages() => nativeLanguages(
    timeout: const Duration(seconds: 10),
    failure: "the device would not say what it can hear and speak",
  );

  @override
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  }) async {
    // A provider's speech model needs only a player; its transcription model
    // needs Silero, which is sherpa's — see [Voice.hasModelCatalog].
    final hears = switch (hearing) {
      null => true,
      HearOnDevice(:final model) => model.isNative,
      HearThrough() => false,
    };
    final speaks = switch (speaking) {
      null => true,
      SpeakOnDevice(:final model) => model.isNative,
      SpeakThrough() => true,
    };
    if (!hears || !speaks) {
      throw LiveFailure(Phrase((tr) => tr.model.iosHasNoDownloadedVoice));
    }
    // The grants are asked on the first listening turn, the way Android's
    // microphone grant is. A refusal arrives over the channel as a recognition
    // error, which is voice mode's to show.
    // `speaker` has no meaning on the system voice and `language` is the
    // picker the settings page draws instead.
    return composeSession(
      hearing == null ? null : NativeSpeechRecognizer(language: language),
      Future.value(switch (speaking) {
        null => null,
        SpeakThrough(:final synthesize) => RemoteSpeaker(synthesize),
        SpeakOnDevice() => NativeTextToSpeech(language: language),
      }),
    );
  }
}
