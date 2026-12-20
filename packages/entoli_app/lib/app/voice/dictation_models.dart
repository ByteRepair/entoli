import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/models.dart" show modelOff, noModel;
import "package:entoli_core/model/voice.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../../providers.dart";
import "../model_role.dart";
import "../settings/model_roles.dart" show DeviceModels, ModelSlot;
import "talk_style.dart";
import "voice_models.dart";
import "voice_slots.dart" show voiceRecognitionSlot;

/// Dictation's streaming model, which no setting names: the provider picked
/// to listen with, as its own streaming model where it has one; with nothing
/// picked, what Automatic finds for the job. Null where none streams, and
/// dictation then listens as voice mode does.
final _streamingProvider = Provider<ModelRef?>(
  (ref) => _streamingPick(
    ref.watch(appSettingsProvider),
    ref.watch(deviceModelsProvider),
  ),
);

/// Whether there is anything to dictate with, which [dictationStart] starts.
final dictationReadyProvider = Provider<bool>(
  (ref) =>
      ref.watch(_streamingProvider) != null ||
      ref.watch(pickedRecognitionProvider) != null,
);

/// What starts a session, [context] being what is written ahead of the words to
/// come. A [StreamingSession] is still to be opened. Null where there is nothing
/// to dictate with.
Future<ListeningSession> Function()? dictationStart(
  Ref ref, {
  required String? Function() context,
}) {
  final settings = ref.read(resolvedSettingsProvider);
  final backend = ref.read(agentBackendProvider);
  final pick = ref.read(_streamingProvider);
  final streaming = pick == null
      ? null
      : backend.resolveModel<StreamingTranscriptionModel>(pick);
  if (streaming != null) {
    final devices = ref.read(liveDevicesProvider);
    return () async => streaming.listen(devices, context: context());
  }
  final hearing = hearingOf(settings, backend, context: context);
  if (hearing == null) return null;
  final port = ref.read(voiceProvider);
  return () => port.start(hearing: hearing, language: settings.voiceLanguage);
}

/// Dictation's job, which no setting names: what the user picked to listen
/// with in voice mode stands for it.
final _dictation = ModelSlot(
  voiceRecognitionSlot.keys,
  ModelRole.dictation,
  suggested: (config) => providerOf(config).streamingTranscriptionModel,
);

ModelRef? _streamingPick(AppSettings s, DeviceModels device) {
  final hears = TalkStyle.of(s.voiceStyle).hearsWith;
  final choice = switch (modelRoles.pickOf(s, hears, device)) {
    noModel => modelRoles.automatic(s, _dictation, device),
    modelOff => noModel,
    // The provider picked to listen with, at its own streaming model.
    (:final providerId, modelId: _) => (providerId: providerId, modelId: null),
  };
  return device.model(_dictation, choice);
}
