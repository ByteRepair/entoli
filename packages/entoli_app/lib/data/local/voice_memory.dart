import "dart:math" as math;

import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";

import "local_engine.dart";

/// Whether voice models fit in what the phone lets this app hold, beside the
/// text models [_engine] has loaded. An iPhone ends an app that grows past its
/// limit, so a pair that does not fit is refused at the start rather than
/// killing the app mid-sentence. Text models are never stopped for it: that
/// would pull the model out from under a chat.
class VoiceMemory {
  const VoiceMemory(this._engine);

  final LocalEngine _engine;

  /// Whether [model] could ever load here, with nothing else loaded.
  bool fits(VoiceModel model) => _engine.budget.holds(model.memory);

  /// What the loaded text models hold.
  int get _held => _engine.running.value.fold<int>(0, (sum, state) {
    final model = _engine.store.downloadedOfSync(state.modelId);
    return sum +
        (model == null ? 0 : ModelBudget.footprintOfBytes(model.bytes));
  });

  /// Throws a [LiveFailure] naming [models] where they do not fit beside the
  /// loaded text models.
  void check(List<VoiceModel> models) {
    final need = models.fold(0, (sum, m) => sum + m.memory);
    final held = _held;
    final budget = _engine.budget;
    if (budget.holds(need, held: held)) return;
    final free = math.max(0, budget.bytes! - held);
    voiceFailed(
      "${models.map((m) => m.id).join(" + ")} need ~$need bytes, $free free",
    );
    throw LiveFailure(
      Phrase(
        (tr) => tr.model.voiceModelsNeedMoreMemory(
          models: models.map((m) => m.name).join(" + "),
          need: formatSize(need),
          free: formatSize(free),
        ),
      ),
    );
  }
}

/// [Voice] with [VoiceMemory.check] ahead of every start.
class MemoryCheckedVoice extends Voice {
  const MemoryCheckedVoice(this._voice, this._memory);

  final Voice _voice;
  final VoiceMemory _memory;

  @override
  bool get hasEngineInstalls => _voice.hasEngineInstalls;

  @override
  bool get hasModelCatalog => _voice.hasModelCatalog;

  @override
  Future<Set<VoiceEngine>> engines() => _voice.engines();

  @override
  ({String recognition, String speech})? get nativePicks => _voice.nativePicks;

  @override
  Future<NativeVoiceEngines> systemEngines() => _voice.systemEngines();

  @override
  Future<List<VoiceLanguage>> systemLanguages() => _voice.systemLanguages();

  @override
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  }) async {
    _memory.check([
      if (hearing case HearOnDevice(:final model)) model,
      if (speaking case SpeakOnDevice(:final model)) model,
    ]);
    return _voice.start(
      hearing: hearing,
      speaking: speaking,
      speaker: speaker,
      language: language,
    );
  }
}
