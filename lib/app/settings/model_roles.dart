import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/setting.dart";

/// A setting that names a model: the provider it is on, and its id there.
typedef ModelRoleKeys = ({Setting<String> provider, Setting<String> model});

void assignRole(AppSettings s, ModelRoleKeys keys, ModelChoice choice) => s.doc
  ..set(keys.provider, choice.providerId)
  ..set(keys.model, choice.modelId);

/// One model setting, and the model each provider suggests for it.
class ModelSlot {
  const ModelSlot(this.keys, {this.suggested, this.shortAsk = false});

  final ModelRoleKeys keys;

  /// A provider's own pick for this role; null where providers suggest
  /// none, as for voice.
  final String? Function(LlmProviderConfig)? suggested;

  /// Whether the device's own small model answers it before any provider.
  final bool shortAsk;

  /// Whether [provider] suggests a model for this role.
  bool suggestedBy(LlmProviderConfig provider) =>
      suggested?.call(provider) != null;

  ModelChoice of(AppSettings s) =>
      (providerId: s.doc.read(keys.provider), modelId: s.doc.read(keys.model));

  void assign(AppSettings s, ModelChoice choice) => assignRole(s, keys, choice);
}

/// Keeps every model setting on a model that is there; see "The model
/// catalog" in `lib/ui/widgets/AGENTS.md`.
class ModelRoleKeeper {
  const ModelRoleKeeper(this.slots);

  final List<ModelSlot> slots;

  /// The slot holding [keys].
  ModelSlot slotOf(ModelRoleKeys keys) =>
      slots.firstWhere((s) => s.keys == keys);

  /// What [slot] holds when the app picked it: the device's own model for a
  /// short ask, else the suggestion of the first provider that has one, as
  /// the picker's reset lands; nothing where none does.
  ModelChoice defaultOf(
    AppSettings s,
    ModelSlot slot, {
    ModelChoice? shortAsks,
  }) => _replacement(s, slot, null, const {}, shortAsks);

  /// Moves what in [s] names a provider in [gone], or a model [listed] (the
  /// whole of what a provider offers, for the providers that say) leaves
  /// out. [shortAsks] is the device's own model. Whether anything moved.
  bool keep(
    AppSettings s, {
    Set<String> gone = const {},
    Map<String, Set<String>> listed = const {},
    ModelChoice? shortAsks,
  }) {
    var moved = false;
    for (final slot in slots) {
      final choice = slot.of(s);
      final provider = choice.providerId;
      if (provider == null) continue;
      final dropped =
          slot.suggested != null &&
          choice.modelId != null &&
          listed[provider]?.contains(choice.modelId) == false;
      if (!gone.contains(provider) && !dropped) continue;
      slot.assign(s, _replacement(s, slot, provider, gone, shortAsks));
      moved = true;
    }
    return moved;
  }

  ModelChoice _replacement(
    AppSettings s,
    ModelSlot slot,
    String? own,
    Set<String> gone,
    ModelChoice? shortAsks,
  ) {
    if (slot.shortAsk && shortAsks != null) return shortAsks;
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
