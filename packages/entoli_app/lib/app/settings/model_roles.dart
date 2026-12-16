import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";

/// A setting that names a model: the provider it is on, and its id there.
typedef ModelRoleKeys = ({Setting<String> provider, Setting<String> model});

/// What answers a new chat.
const ModelRoleKeys defaultRole = (
  provider: SettingKeys.defaultProviderId,
  model: SettingKeys.defaultModelId,
);

/// What names a chat.
const ModelRoleKeys titleRole = (
  provider: SettingKeys.titleProviderId,
  model: SettingKeys.titleModelId,
);

/// What suggests replies under an answer.
const ModelRoleKeys suggestRole = (
  provider: SettingKeys.suggestProviderId,
  model: SettingKeys.suggestModelId,
);

/// What classifies a command in auto mode.
const ModelRoleKeys classifierRole = (
  provider: SettingKeys.classifierProviderId,
  model: SettingKeys.classifierModelId,
);

/// What writes memories in the background.
const ModelRoleKeys memoryRole = (
  provider: SettingKeys.memoryProviderId,
  model: SettingKeys.memoryModelId,
);

/// What makes the agent's images.
const ModelRoleKeys imageRole = (
  provider: SettingKeys.imageProviderId,
  model: SettingKeys.imageModelId,
);

void assignRole(AppSettings s, ModelRoleKeys keys, ModelChoice choice) => s.doc
  ..set(keys.provider, choice.providerId)
  ..set(keys.model, choice.modelId);

/// One model setting, and the model each provider suggests for it.
class ModelSlot {
  const ModelSlot(
    this.keys, {
    this.suggested,
    this.shortAsk = false,
    this.listed = true,
  });

  final ModelRoleKeys keys;

  /// A provider's own pick for this role; null where providers suggest
  /// none.
  final String? Function(LlmProviderConfig)? suggested;

  /// Whether a provider's own list of models names every one it has for
  /// this role. Not a voice model, which no endpoint lists.
  final bool listed;

  /// Whether the device's own small model answers it before any provider.
  final bool shortAsk;

  /// Whether [provider] suggests a model for this role.
  bool suggestedBy(LlmProviderConfig provider) =>
      suggested?.call(provider) != null;

  /// A model named with no provider is on the provider the key falls back
  /// to, which is never written down: an on-device voice model.
  ModelChoice of(AppSettings s) {
    final modelId = s.doc.read(keys.model);
    return (
      providerId:
          s.doc.read(keys.provider) ??
          switch (keys.provider) {
            DefaultedSetting(:final fallback) when modelId != null => fallback,
            _ => null,
          },
      modelId: modelId,
    );
  }

  void assign(AppSettings s, ModelChoice choice) => assignRole(s, keys, choice);
}

/// What this device answers a role with by itself, ahead of any provider:
/// its small model for the short asks, its own engines for voice.
typedef DeviceModels = Map<ModelRoleKeys, ModelChoice>;

/// Keeps every model setting on a model that is there; see "The model
/// catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`.
class ModelRoleKeeper {
  const ModelRoleKeeper(this.slots);

  final List<ModelSlot> slots;

  /// The slot holding [keys].
  ModelSlot slotOf(ModelRoleKeys keys) =>
      slots.firstWhere((s) => s.keys == keys);

  /// What [slot] holds when the app picked it: the [device]'s own model
  /// where it has one for it, else the suggestion of the first provider that has one, as
  /// the picker's reset lands; nothing where none does.
  ModelChoice defaultOf(
    AppSettings s,
    ModelSlot slot, {
    DeviceModels device = const {},
  }) {
    final pick = _replacement(s, slot, null, const {}, device);
    if (pick.providerId != null || !slot.shortAsk) return pick;
    // Adopting a model no provider suggests from hands it the short asks too.
    final main = slotOf(defaultRole).of(s);
    return main.modelId != null ? main : pick;
  }

  /// Moves what in [s] names a provider in [gone], or a model [listed] (the
  /// whole of what a provider offers, for the providers that say) leaves
  /// out. Whether anything moved.
  bool keep(
    AppSettings s, {
    Set<String> gone = const {},
    Map<String, Set<String>> listed = const {},
    DeviceModels device = const {},
  }) {
    var moved = false;
    for (final slot in slots) {
      final choice = slot.of(s);
      final provider = choice.providerId;
      if (provider == null) continue;
      final dropped =
          slot.listed &&
          slot.suggested != null &&
          choice.modelId != null &&
          listed[provider]?.contains(choice.modelId) == false;
      if (!gone.contains(provider) && !dropped) continue;
      slot.assign(s, _replacement(s, slot, provider, gone, device));
      moved = true;
    }
    return moved;
  }

  ModelChoice _replacement(
    AppSettings s,
    ModelSlot slot,
    String? own,
    Set<String> gone,
    DeviceModels device,
  ) {
    if (device[slot.keys] case final own?) return own;
    final candidates = [
      ...s.llmProviders.where((p) => p.id == own),
      ...s.llmProviders.where((p) => p.id != own),
    ];
    for (final p in candidates) {
      if (!gone.contains(p.id) && slot.suggestedBy(p)) {
        // A null model id follows the preset's suggestion as it changes.
        return (providerId: p.id, modelId: null);
      }
    }
    return (providerId: null, modelId: null);
  }
}
