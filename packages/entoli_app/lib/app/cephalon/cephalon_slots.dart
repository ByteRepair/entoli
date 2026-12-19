import "package:entoli_core/agent/llm/providers/provider.dart"
    show OpenAiCompatibleProvider;
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/settings/keys.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../model_role.dart";
import "../settings/model_roles.dart";

/// The chat model that drives the desktop from screenshots: one that reads
/// images.
const cephalonVisionSlot = ModelSlot(
  (
    provider: SettingKeys.cephalonVisionProviderId,
    model: SettingKeys.cephalonVisionModelId,
  ),
  ModelRole.vision,
  suggested: LlmProviderConfig.chatDefaultOf,
);

/// The model that watches the desktop as live video.
const cephalonVideoSlot = ModelSlot(
  (
    provider: SettingKeys.cephalonVideoProviderId,
    model: SettingKeys.cephalonVideoModelId,
  ),
  ModelRole.desktopVideo,
  suggested: _suggestedVideo,
);

/// A provider's live model, where that model also watches the desktop.
String? _suggestedVideo(LlmProviderConfig config) {
  final provider = providerOf(config);
  final live = provider.liveModel;
  return live != null &&
          provider is OpenAiCompatibleProvider &&
          provider.watchesDesktop(live, null)
      ? live
      : null;
}
