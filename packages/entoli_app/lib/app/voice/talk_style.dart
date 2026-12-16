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

/// What one [VoiceStyle] is: whether the models it talks with are there, and
/// the dialogue it holds with them.
sealed class TalkStyle {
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

  /// Whether every model it needs is picked, and served on this platform.
  bool ready(Ref ref);

  /// A dialogue for one session on [stage], not yet open. Null where it is
  /// not [ready].
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage);
}

/// A style that hears with one model and speaks with another.
sealed class _HearsAndSpeaks extends TalkStyle {
  const _HearsAndSpeaks();

  @override
  ModelSlot get hearsWith => voiceRecognitionSlot;

  @override
  bool ready(Ref ref) =>
      ref.watch(speechReadyProvider) &&
      ref.watch(pickedRecognitionProvider) != null;

  /// What opens the two. Null where either is missing.
  Future<VoiceSession> Function()? _opening(Ref ref) {
    final settings = ref.read(resolvedSettingsProvider);
    final (:hearing, :speaking) = voicePicks(
      settings,
      ref.read(agentBackendProvider),
    );
    if (hearing == null || speaking == null) return null;
    return () => ref
        .read(voiceProvider)
        .start(
          hearing: hearing,
          speaking: speaking,
          speaker: speakerOf(speaking, settings),
          language: settings.voiceLanguage,
        );
  }
}

class TurnsStyle extends _HearsAndSpeaks {
  const TurnsStyle();

  @override
  String name(Translations tr) => tr.settings.takingTurns;

  @override
  String about(Translations tr) => tr.settings.youSpeakTheAgent;

  @override
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage) => switch (_opening(ref)) {
    final open? => TurnsDialogue(stage, open),
    null => null,
  };
}

class ConversationStyle extends _HearsAndSpeaks {
  const ConversationStyle();

  @override
  String name(Translations tr) => tr.settings.aConversation;

  @override
  String about(Translations tr) => tr.settings.aQuickModelTalks;

  @override
  bool ready(Ref ref) =>
      super.ready(ref) && ref.watch(pickedTalkerProvider) != null;

  @override
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage) {
    final talker = voiceTalkerSlot.pick(ref.read(resolvedSettingsProvider));
    final open = _opening(ref);
    if (talker == null || open == null) return null;
    final model = ref
        .read(agentBackendProvider)
        .resolveModel<ChatModel>(talker);
    return model == null ? null : LiveDialogue(stage, model.converse(open));
  }
}

class RealtimeStyle extends TalkStyle {
  const RealtimeStyle();

  @override
  String name(Translations tr) => tr.settings.realtime;

  @override
  String about(Translations tr) => tr.settings.oneModelHearsYou;

  @override
  ModelSlot get hearsWith => voiceLiveSlot;

  @override
  bool ready(Ref ref) => ref.watch(pickedLiveModelProvider) != null;

  @override
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage) {
    final settings = ref.read(resolvedSettingsProvider);
    final pick = voiceLiveSlot.pick(settings);
    if (pick == null) return null;
    final model = ref
        .read(agentBackendProvider)
        .resolveModel<SpeechToSpeechModel>(pick);
    if (model == null) return null;
    return LiveDialogue(
      stage,
      model.converse(
        ref.read(liveDevicesProvider),
        voice: settings.voiceLiveVoice,
      ),
    );
  }
}

/// Whether the composer draws its voice button: the models of the style the
/// user picked are picked and usable. Anything less and pressing it could
/// only lead to an apology.
final voiceReadyProvider = Provider<bool>(
  (ref) => TalkStyle.of(
    ref.watch(appSettingsProvider.select((s) => s.voiceStyle)),
  ).ready(ref),
);
