import "package:entoli_core/agent/llm/providers/provider.dart" show resolveIn;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart" show TinyAsrModel;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/builtin/llm/on_device_provider.dart"
    show OnDeviceTranscriptionModel;
import "../../providers.dart";
import "../settings/model_roles.dart" show ModelSlot;
import "voice_slots.dart";

/// What [setting] picks as the [T] some provider serves on this platform, or
/// null; a system-engine pick is served only where the device has the engine.
T? servedPick<T extends Model>(
  Ref ref,
  ModelRef? Function(AppSettings) setting,
) {
  final pick = ref.watch(resolvedSettingsProvider.select(setting));
  if (pick == null) return null;
  final device = ref.watch(deviceModelsProvider);
  return resolveIn<T>(device.serving, pick, (_) => device.host);
}

/// What finds the model a slot's setting comes to, as the kind asked for; null
/// where nothing is picked or no provider serves it on this platform.
typedef SlotModels = T? Function<T extends Model>(ModelSlot slot);

/// [SlotModels] to look at, as the settings and the providers change.
SlotModels watchedModels(Ref ref) =>
    <T extends Model>(slot) => servedPick<T>(ref, slot.pick);

/// [SlotModels] to run, each over its provider's client.
SlotModels runnableModels(Ref ref) {
  final settings = ref.read(resolvedSettingsProvider);
  final backend = ref.read(agentBackendProvider);
  return <T extends Model>(slot) => switch (slot.pick(settings)) {
    final pick? => backend.resolveModel<T>(pick),
    null => null,
  };
}

/// The voice picks as what they resolve to for the settings that depend on
/// which kind of model each is; looked at, not run, since a session gets its
/// own from the backend.
final pickedRecognitionProvider = Provider<TranscriptionModel?>(
  (ref) => servedPick<TranscriptionModel>(ref, voiceRecognitionSlot.pick),
);

final pickedSpeechProvider = Provider<SynthesisModel?>(
  (ref) => servedPick<SynthesisModel>(ref, voiceSpeechSlot.pick),
);

/// Whether the pick in a slot is the system's own engine, which is asked for a
/// language where a model has those it was trained on.
final systemEngineProvider = Provider.family<bool, ModelSlot>(
  (ref, slot) => switch (servedPick<Model>(ref, slot.pick)) {
    TranscriptionModel(:final systemEngine) ||
    SynthesisModel(:final systemEngine) => systemEngine,
    _ => false,
  },
);

/// What the voice language can be set to for a slot's pick: the system
/// engine's languages, or a multi-language TinyASR pack's own, which is all a
/// desktop has; empty where the pick takes none.
final voiceLanguagesProvider = Provider.family<List<VoiceLanguage>, ModelSlot>((
  ref,
  slot,
) {
  if (ref.watch(systemEngineProvider(slot))) {
    return ref.watch(systemVoiceLanguagesProvider).value ?? const [];
  }
  return switch (servedPick<Model>(ref, slot.pick)) {
    OnDeviceTranscriptionModel(
      model: TinyAsrModel(multilingual: true, :final codes),
    ) =>
      [
        for (final code in codes)
          VoiceLanguage(tag: code, name: TinyAsrModel.endonym(code)),
      ],
    _ => const [],
  };
});

/// Whether a slot's pick, with no voice language set, hears which one is
/// spoken rather than taking the device's: a multi-language TinyASR pack,
/// through tinylid.
final detectsLanguageProvider = Provider.family<bool, ModelSlot>(
  (ref, slot) => switch (servedPick<Model>(ref, slot.pick)) {
    OnDeviceTranscriptionModel(model: TinyAsrModel(lid: _?)) => true,
    _ => false,
  },
);

/// Whether a message can be read out: a speech model picked that a provider
/// serves, less than voice mode needs since reading out has nothing to hear.
final speechReadyProvider = Provider<bool>(
  (ref) => ref.watch(pickedSpeechProvider) != null,
);

final pickedLiveModelProvider = Provider<SpeechToSpeechModel?>(
  (ref) => servedPick<SpeechToSpeechModel>(ref, voiceLiveSlot.pick),
);

/// A voice picked by a provider's name for it: the setting that holds it, the
/// names to pick from, and what reads a sample in it, null where nothing can.
typedef NamedVoice = ({
  Setting<String> setting,
  List<String> voices,
  VoicePick? sample,
});

/// The voice the speech model reads in, where it names its voices.
final readingVoiceProvider = Provider<NamedVoice?>((ref) {
  final speech = ref.watch(pickedSpeechProvider);
  if (speech == null || !speech.namesVoices) return null;
  return (
    setting: SettingKeys.voiceSpeechVoice,
    voices: speech.voices,
    sample: ref.watch(resolvedSettingsProvider.select(readingPick)),
  );
});

/// The voice the speech-to-speech model answers in.
final answeringVoiceProvider = Provider<NamedVoice?>((ref) {
  final live = ref.watch(pickedLiveModelProvider);
  if (live == null) return null;
  final voice = ref.watch(appSettingsProvider.select((s) => s.voiceLiveVoice));
  return (
    setting: SettingKeys.voiceLiveVoice,
    voices: live.voices,
    sample: switch (live.sampler) {
      final reader? => (model: reader, voice: voice),
      null => null,
    },
  );
});

/// [pick] as what speaks, or null where no provider serves it.
Speaking? speakingOf(VoicePick? pick, AgentBackend backend) => pick == null
    ? null
    : backend
          .resolveModel<SynthesisModel>(pick.model)
          ?.speaking(voice: pick.voice);

/// The recognition pick as what listens, or null where no provider serves it;
/// [context] is what is written ahead of each utterance.
Hearing? hearingOf(
  AppSettings settings,
  AgentBackend backend, {
  String? Function()? context,
}) {
  final pick = voiceRecognitionSlot.pick(settings);
  return pick == null
      ? null
      : backend
            .resolveModel<TranscriptionModel>(pick)
            ?.hearing(context: context);
}

/// Which of [speaking]'s speakers is used.
int speakerOf(Speaking speaking, AppSettings settings) => switch (speaking) {
  SpeakOnDevice(:final model) => speakerAmong(
    model.speakers,
    settings.voiceSpeaker,
  ),
  _ => settings.voiceSpeaker,
};
