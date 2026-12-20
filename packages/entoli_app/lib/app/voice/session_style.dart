import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../settings/model_roles.dart" show ModelSlot;
import "voice_dialogue.dart";
import "voice_models.dart";

/// One way to hold a session over a chat: the models it needs, [M] once they
/// are found, and the dialogue it holds with them. Voice mode's are
/// `TalkStyle`s and Cephalon's `DriveStyle`s; the session, its seat and its
/// microphone are the same under each.
abstract class SessionStyle<M extends Object> {
  const SessionStyle();

  String name(Translations tr);
  String about(Translations tr);

  /// The model settings it needs, in the order they are offered.
  List<ModelSlot> get slots;

  /// What the user is told where a model is missing.
  Phrase get notReady;

  /// Whether a session starts with the microphone shut.
  bool startsMuted(AppSettings settings);

  /// Its models out of [models], null where any is missing. The one answer to
  /// what it needs, for [ready] and [dialogue] both.
  M? found(SlotModels models);

  /// A dialogue over [models], not yet open.
  VoiceDialogue over(M models, Ref ref, VoiceStage stage);

  /// Whether every model it needs is picked, and served on this platform.
  bool ready(Ref ref) => found(watchedModels(ref)) != null;

  /// A dialogue for one session on [stage], not yet open. Null where it is
  /// not [ready].
  VoiceDialogue? dialogue(Ref ref, VoiceStage stage) =>
      switch (found(runnableModels(ref))) {
        final models? => over(models, ref, stage),
        null => null,
      };
}
