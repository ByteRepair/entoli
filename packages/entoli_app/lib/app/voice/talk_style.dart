import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../settings/model_roles.dart" show ModelSlot;
import "live_dialogue.dart";
import "turns_dialogue.dart";
import "voice_dialogue.dart";
import "voice_models.dart";
import "voice_slots.dart";

/// What one [VoiceStyle] is: the models it talks with, [M] once they are
/// found, and the dialogue it holds with them.
sealed class TalkStyle<M extends Object> {
  const TalkStyle();

  static TalkStyle of(VoiceStyle style) => switch (style) {
    VoiceStyle.turns => const TurnsStyle(),
    VoiceStyle.conversation => const ConversationStyle(),
    VoiceStyle.realtime => const RealtimeStyle(),
  };

  String name(Translations tr);
  String about(Translations tr);

  /// What its user is heard by.
  ModelSlot get hearsWith;

  /// The model settings it talks with, in the order they are offered.
  List<ModelSlot> get slots;

  /// Its models out of [models], null where any is missing. The one answer to
  /// what it needs, for [ready] and [dialogue] both.
  M? _found(SlotModels models);

  VoiceDialogue _over(M models, Ref ref, VoiceStage stage);

  /// Whether every model it needs is picked, and served on this platform.
  bool ready(Ref ref) => _found(watchedModels(ref)) != null;

  /// A dialogue for one session on [stage], not yet open. Null where it is
  /// not [ready].
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage) =>
      switch (_found(runnableModels(ref))) {
        final models? => _over(models, ref, stage),
        null => null,
      };
}

/// A model that hears and one that speaks, which a voice session is opened
/// with.
class _Engines {
  const _Engines(this._hears, this._speaks);

  static _Engines? found(SlotModels models) {
    final hears = models<TranscriptionModel>(voiceRecognitionSlot);
    final speaks = models<SynthesisModel>(voiceSpeechSlot);
    return hears == null || speaks == null ? null : _Engines(hears, speaks);
  }

  final TranscriptionModel _hears;
  final SynthesisModel _speaks;

  /// What opens a session with the two, as the settings have them now.
  Future<VoiceSession> Function() opening(Ref ref) {
    final settings = ref.read(resolvedSettingsProvider);
    final speaking = _speaks.speaking(voice: settings.voiceSpeechVoice);
    return () => ref
        .read(voiceProvider)
        .start(
          hearing: _hears.hearing(),
          speaking: speaking,
          speaker: speakerOf(speaking, settings),
          language: settings.voiceLanguage,
        );
  }
}

class TurnsStyle extends TalkStyle<_Engines> {
  const TurnsStyle();

  @override
  String name(Translations tr) => tr.settings.takingTurns;

  @override
  String about(Translations tr) => tr.settings.youSpeakTheAgent;

  @override
  ModelSlot get hearsWith => voiceRecognitionSlot;

  @override
  List<ModelSlot> get slots => const [voiceRecognitionSlot, voiceSpeechSlot];

  @override
  _Engines? _found(SlotModels models) => _Engines.found(models);

  @override
  VoiceDialogue _over(_Engines models, Ref ref, VoiceStage stage) =>
      TurnsDialogue(stage, models.opening(ref));
}

/// A chat model that talks through the two.
typedef _Talker = ({ChatModel model, _Engines engines});

class ConversationStyle extends TalkStyle<_Talker> {
  const ConversationStyle();

  @override
  String name(Translations tr) => tr.settings.aConversation;

  @override
  String about(Translations tr) => tr.settings.aQuickModelTalks;

  @override
  ModelSlot get hearsWith => voiceRecognitionSlot;

  @override
  List<ModelSlot> get slots => const [
    voiceTalkerSlot,
    voiceRecognitionSlot,
    voiceSpeechSlot,
  ];

  @override
  _Talker? _found(SlotModels models) {
    final model = models<ChatModel>(voiceTalkerSlot);
    final engines = _Engines.found(models);
    return model == null || engines == null
        ? null
        : (model: model, engines: engines);
  }

  @override
  VoiceDialogue _over(_Talker models, Ref ref, VoiceStage stage) =>
      LiveDialogue(stage, models.model.converse(models.engines.opening(ref)));
}

class RealtimeStyle extends TalkStyle<SpeechToSpeechModel> {
  const RealtimeStyle();

  @override
  String name(Translations tr) => tr.settings.realtime;

  @override
  String about(Translations tr) => tr.settings.oneModelHearsYou;

  @override
  ModelSlot get hearsWith => voiceLiveSlot;

  @override
  List<ModelSlot> get slots => const [voiceLiveSlot];

  @override
  SpeechToSpeechModel? _found(SlotModels models) => models(voiceLiveSlot);

  @override
  VoiceDialogue _over(SpeechToSpeechModel models, Ref ref, VoiceStage stage) =>
      LiveDialogue(
        stage,
        models.converse(
          ref.read(liveDevicesProvider),
          voice: ref.read(resolvedSettingsProvider).voiceLiveVoice,
        ),
      );
}

/// Whether asking for voice mode opens it, the style the user picked having
/// its models, or offers the settings that would let it.
final voiceReadyProvider = Provider<bool>(
  (ref) => TalkStyle.of(
    ref.watch(appSettingsProvider.select((s) => s.voiceStyle)),
  ).ready(ref),
);
