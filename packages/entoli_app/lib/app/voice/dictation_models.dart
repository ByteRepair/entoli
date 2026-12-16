import "package:collection/collection.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../../providers.dart";
import "talk_style.dart";
import "voice_models.dart";
import "voice_slots.dart";

/// Whether there is anything to dictate with, which [dictationStart] starts:
/// a streaming model where the provider that hears voice mode has one, the
/// recognition model otherwise.
final dictationReadyProvider = Provider<bool>(
  (ref) =>
      servedPick<StreamingTranscriptionModel>(ref, _streamingPick) != null ||
      ref.watch(pickedRecognitionProvider) != null,
);

/// What starts a session, [context] being what is written ahead of the words to
/// come. A [StreamingSession] is still to be opened. Null where there is nothing
/// to dictate with.
Future<ListeningSession> Function()? dictationStart(
  Ref ref, {
  required String? Function() context,
}) {
  final settings = ref.read(appSettingsProvider);
  final backend = ref.read(agentBackendProvider);
  T? picked<T extends Model>(ModelRef? pick) =>
      pick == null ? null : backend.resolveModel<T>(pick);

  final streaming = picked<StreamingTranscriptionModel>(
    _streamingPick(settings),
  );
  if (streaming != null) {
    final devices = ref.read(liveDevicesProvider);
    return () async => streaming.listen(devices, context: context());
  }
  final model = picked<TranscriptionModel>(voiceRecognitionSlot.pick(settings));
  if (model == null) return null;
  final port = ref.read(voiceProvider);
  return () => port.start(
    hearing: model.hearing(context: context),
    language: settings.voiceLanguage,
  );
}

ModelRef? _streamingPick(AppSettings s) {
  final hears = TalkStyle.of(s.voiceStyle).hearsWith.pick(s);
  final config = s.llmProviders.firstWhereOrNull(
    (p) => p.id == hears?.providerId,
  );
  if (config == null) return null;
  return refOf((
    providerId: config.id,
    modelId: providerOf(config).streamingTranscriptionModel,
  ));
}
