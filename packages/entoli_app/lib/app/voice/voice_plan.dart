import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/models.dart";

/// What voice mode listens and speaks with, as the catalog page offers it:
/// an on-device model under [localProviderId], a provider's under its id.
ModelChoice voiceRecognitionChoice(AppSettings s) => (
  providerId: s.voiceRecognitionModelId == null
      ? null
      : s.voiceRecognitionProviderId,
  modelId: s.voiceRecognitionModelId,
);

ModelChoice voiceSpeechChoice(AppSettings s) => (
  providerId: s.voiceSpeechModelId == null ? null : s.voiceSpeechProviderId,
  modelId: s.voiceSpeechModelId,
);

ModelChoice voiceConversationChoice(AppSettings s) => (
  providerId: s.voiceConversationProviderId,
  modelId: s.voiceConversationModelId,
);

ModelChoice voiceSpeechToSpeechChoice(AppSettings s) => (
  providerId: s.voiceSpeechToSpeechProviderId,
  modelId: s.voiceSpeechToSpeechModelId,
);

/// [choice] as a ref, where it names a model.
ModelRef? refOf(ModelChoice choice) => switch (choice) {
  (providerId: final String providerId, modelId: final String modelId) => (
    providerId: providerId,
    modelId: modelId,
  ),
  _ => null,
};

/// What [resolve] makes of [choice], null where it names no model.
M? resolveChoice<M extends Model>(
  ModelChoice choice,
  T? Function<T extends Model>(ModelRef ref) resolve,
) => switch (refOf(choice)) {
  final ref? => resolve<M>(ref),
  null => null,
};

/// How voice mode is held, which is decided here and nowhere else, by what the
/// picks resolve to: a model that does it all, else three that do it together,
/// else two that take turns with the agent.
sealed class VoicePlan {
  const VoicePlan();

  /// Null where the picks give nothing to hold it with.
  static VoicePlan? of(
    AppSettings settings,
    T? Function<T extends Model>(ModelRef ref) resolve,
  ) {
    M? picked<M extends Model>(ModelChoice choice) =>
        resolveChoice<M>(choice, resolve);
    if (picked<SpeechToSpeechModel>(voiceSpeechToSpeechChoice(settings))
        case final model?) {
      return SpeechToSpeechPlan(model);
    }
    final hearing = picked<TranscriptionModel>(
      voiceRecognitionChoice(settings),
    );
    final speaking = picked<SynthesisModel>(voiceSpeechChoice(settings));
    if (hearing == null || speaking == null) return null;
    return switch (picked<ChatModel>(voiceConversationChoice(settings))) {
      final talking? => ConversationPlan(talking, hearing, speaking),
      null => TurnsPlan(hearing, speaking),
    };
  }
}

/// A live conversation with one model.
final class SpeechToSpeechPlan extends VoicePlan {
  const SpeechToSpeechPlan(this.model);
  final SpeechToSpeechModel model;
}

/// A live conversation put together from three.
final class ConversationPlan extends VoicePlan {
  const ConversationPlan(this.talking, this.hearing, this.speaking);
  final ChatModel talking;
  final TranscriptionModel hearing;
  final SynthesisModel speaking;
}

/// The user and the agent taking turns, through two.
final class TurnsPlan extends VoicePlan {
  const TurnsPlan(this.hearing, this.speaking);
  final TranscriptionModel hearing;
  final SynthesisModel speaking;
}
