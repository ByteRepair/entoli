import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_capability.dart" show ModelRef;
import "package:entoli_core/model/settings/keys.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../settings/model_roles.dart";

/// What voice mode listens and speaks with: an on-device model under
/// [localProviderId], a provider's under its id.
const voiceRecognitionSlot = ModelSlot(
  (
    provider: SettingKeys.voiceRecognitionProviderId,
    model: SettingKeys.voiceRecognitionModelId,
  ),
  suggested: _suggestedRecognition,
  listed: false,
);

const voiceSpeechSlot = ModelSlot(
  (
    provider: SettingKeys.voiceSpeechProviderId,
    model: SettingKeys.voiceSpeechModelId,
  ),
  suggested: _suggestedSpeech,
  listed: false,
);

/// What holds a realtime conversation by itself.
const voiceLiveSlot = ModelSlot(
  (
    provider: SettingKeys.voiceLiveProviderId,
    model: SettingKeys.voiceLiveModelId,
  ),
  suggested: _suggestedLive,
  listed: false,
);

/// The chat model that talks between the two.
const voiceTalkerSlot = ModelSlot(
  (
    provider: SettingKeys.voiceTalkerProviderId,
    model: SettingKeys.voiceTalkerModelId,
  ),
  suggested: LlmProviderConfig.lightDefaultOf,
  chats: true,
);

/// The model each provider suggests for one of voice mode's pickers, which is
/// what its Default entry there resolves to.
String? _suggestedRecognition(LlmProviderConfig config) =>
    providerOf(config).transcriptionModel;

String? _suggestedSpeech(LlmProviderConfig config) =>
    providerOf(config).speechModel;

String? _suggestedLive(LlmProviderConfig config) =>
    providerOf(config).liveModel;

/// A speech model and which of its voices, by its provider's name for one.
typedef VoicePick = ({ModelRef model, String? voice});

/// What reads a message out in [s], settings as they resolve, or null with
/// nothing to read it.
VoicePick? readingPick(AppSettings s) => switch (voiceSpeechSlot.pick(s)) {
  final model? => (model: model, voice: s.voiceSpeechVoice),
  null => null,
};
