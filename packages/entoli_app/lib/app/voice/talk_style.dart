import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../settings/model_roles.dart" show ModelSlot;
import "live_dialogue.dart";
import "session_style.dart";
import "turns_dialogue.dart";
import "voice_dialogue.dart";
import "voice_models.dart";
import "voice_slots.dart";

/// What one [VoiceStyle] is.
sealed class TalkStyle<M extends Object> extends SessionStyle<M> {
  const TalkStyle();

  static TalkStyle of(VoiceStyle style) => switch (style) {
    VoiceStyle.turns => const TurnsStyle(),
    VoiceStyle.conversation => const ConversationStyle(),
    VoiceStyle.realtime => const RealtimeStyle(),
  };

  /// What its user is heard by.
  ModelSlot get hearsWith;

  @override
  Phrase get notReady => Phrase((tr) => tr.chat.pickHowYouTalkAnd);

  @override
  bool startsMuted(AppSettings settings) => settings.voiceTouchToSpeak;
}

/// A model that hears and one that speaks, which a voice session is opened
/// with.
class VoiceEngines {
  const VoiceEngines(this._hears, this._speaks);

  static VoiceEngines? found(SlotModels models) {
    final hears = models<TranscriptionModel>(voiceRecognitionSlot);
    final speaks = models<SynthesisModel>(voiceSpeechSlot);
    return hears == null || speaks == null ? null : VoiceEngines(hears, speaks);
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

class TurnsStyle extends TalkStyle<VoiceEngines> {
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
  VoiceEngines? found(SlotModels models) => VoiceEngines.found(models);

  @override
  VoiceDialogue over(VoiceEngines models, Ref ref, VoiceStage stage) =>
      TurnsDialogue(
        stage,
        models.opening(ref),
        converse: runnableModels(ref)<ChatModel>(voiceTalkerSlot)?.converse,
      );
}

/// A chat model that talks through the two.
typedef VoiceTalker = ({ChatModel model, VoiceEngines engines});

class ConversationStyle extends TalkStyle<VoiceTalker> {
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
  VoiceTalker? found(SlotModels models) {
    final model = models<ChatModel>(voiceTalkerSlot);
    final engines = VoiceEngines.found(models);
    return model == null || engines == null
        ? null
        : (model: model, engines: engines);
  }

  @override
  VoiceDialogue over(VoiceTalker models, Ref ref, VoiceStage stage) =>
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
  SpeechToSpeechModel? found(SlotModels models) => models(voiceLiveSlot);

  @override
  VoiceDialogue over(SpeechToSpeechModel models, Ref ref, VoiceStage stage) =>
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
