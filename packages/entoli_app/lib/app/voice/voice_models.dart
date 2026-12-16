import "package:entoli_core/agent/llm/hosted_models.dart" show ModelHost;
import "package:entoli_core/agent/llm/providers/provider.dart" show resolveIn;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../settings/model_roles.dart" show ModelSlot;
import "voice_slots.dart";

/// What finds the model a slot's setting comes to, as the kind asked for.
/// Null where nothing is picked, or no provider serves it on this platform.
typedef SlotModels = T? Function<T extends Model>(ModelSlot slot);

/// [SlotModels] to look at, as the settings and the providers change. A
/// system-engine pick is served only where the device has the engine, so a
/// settings file carried off a phone does not light up voice on a machine
/// that cannot use it.
SlotModels watchedModels(Ref ref) => <T extends Model>(slot) {
  final pick = ref.watch(resolvedSettingsProvider.select(slot.pick));
  if (pick == null) return null;
  final host = ModelHost.resolving(
    cutsUtterances: ref.watch(voiceProvider).hasModelCatalog,
  );
  return resolveIn<T>(ref.watch(modelProvidersProvider), pick, (_) => host);
};

/// [SlotModels] to run, each over its provider's client.
SlotModels runnableModels(Ref ref) {
  final settings = ref.read(resolvedSettingsProvider);
  final backend = ref.read(agentBackendProvider);
  return <T extends Model>(slot) => switch (slot.pick(settings)) {
    final pick? => backend.resolveModel<T>(pick),
    null => null,
  };
}

/// The voice picks as what they resolve to, for the settings that depend on
/// which kind of model each is. Resolved to look at, not to run: a session
/// gets its own from the backend.
final pickedRecognitionProvider = Provider<TranscriptionModel?>(
  (ref) => watchedModels(ref)(voiceRecognitionSlot),
);

final pickedSpeechProvider = Provider<SynthesisModel?>(
  (ref) => watchedModels(ref)(voiceSpeechSlot),
);

/// Whether a message can be read out: a speech model picked that a provider
/// serves. Less than voice mode needs, reading a message out having nothing to
/// hear.
final speechReadyProvider = Provider<bool>(
  (ref) => ref.watch(pickedSpeechProvider) != null,
);

final pickedLiveModelProvider = Provider<SpeechToSpeechModel?>(
  (ref) => watchedModels(ref)(voiceLiveSlot),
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

/// Which of [speaking]'s speakers is used.
int speakerOf(Speaking speaking, AppSettings settings) => switch (speaking) {
  SpeakOnDevice(:final model) => speakerAmong(
    model.speakers,
    settings.voiceSpeaker,
  ),
  _ => settings.voiceSpeaker,
};
