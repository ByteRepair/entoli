import "package:collection/collection.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../../providers.dart";
import "talk_style.dart";
import "voice_models.dart";

/// Whether there is anything to dictate with, which [dictationOpening] opens:
/// a streaming model where the provider that hears voice mode has one, the
/// recognition model otherwise.
final dictationReadyProvider = Provider<bool>(
  (ref) =>
      servedPick<StreamingTranscriptionModel>(ref, _streamingPick) != null ||
      ref.watch(pickedRecognitionProvider) != null,
);

/// What opens the microphone, [context] being what is written ahead of the
/// words to come. Null where there is nothing to dictate with.
Future<ListeningSession> Function()? dictationOpening(
  Ref ref, {
  required String? Function() context,
}) {
  final settings = ref.read(appSettingsProvider);
  final backend = ref.read(agentBackendProvider);
  if (_streamingPick(settings) case final pick?) {
    final model = backend.resolveModel<StreamingTranscriptionModel>(pick);
    if (model != null) {
      final devices = ref.read(liveDevicesProvider);
      return () => model.listen(devices, context: context());
    }
  }
  final hearing = voicePicks(settings, backend).hearing;
  if (hearing == null) return null;
  final port = ref.read(voiceProvider);
  return () => port.start(
    hearing: hearing.withContext(context),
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
