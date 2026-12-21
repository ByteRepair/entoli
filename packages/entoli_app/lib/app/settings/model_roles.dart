import "package:collection/collection.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ModelHost;
import "package:entoli_core/agent/llm/providers/provider.dart" show LlmProvider;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/model_capability.dart"
    show ChatModel, ModelRef;
import "package:entoli_core/model/model_registry.dart" show modelInfoOf;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";

import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../model_role.dart";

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

/// A provider's own pick for new chats, and for the lighter jobs.
String? suggestedChat(LlmProvider provider) => provider.chatModel;
String? suggestedLight(LlmProvider provider) => provider.lightModel;

void assignRole(AppSettings s, ModelRoleKeys keys, ModelChoice choice) => s.doc
  ..set(keys.provider, choice.providerId)
  ..set(keys.model, choice.modelId);

/// One model setting, and the model each provider suggests for it.
class ModelSlot {
  const ModelSlot(this.keys, this.role, {required this.suggested});

  final ModelRoleKeys keys;

  /// What its model is for, which decides what its picker offers.
  final ModelRole role;

  /// A provider's own pick for this role, null where it has none.
  final String? Function(LlmProvider) suggested;

  /// Whether a provider's own list of models names every one it has for
  /// this role. Not a voice model, which no endpoint lists.
  bool get listed => !role.voice;

  /// Whether a chat model answers it, so the chat's own can where its
  /// provider suggests nothing lighter.
  bool get chats => role.chat;

  ModelChoice of(AppSettings s) =>
      (providerId: s.doc.read(keys.provider), modelId: s.doc.read(keys.model));

  void assign(AppSettings s, ModelChoice choice) => assignRole(s, keys, choice);

  /// The model it comes to in [s], settings [ModelRoles.resolve] answered:
  /// the one it names, or for a provider's Default entry the one that
  /// provider suggests. Null where it comes to none.
  ModelRef? pick(AppSettings s) {
    final (:providerId, :modelId) = of(s);
    if (providerId == null) return null;
    final config = s.llmProviders.firstWhereOrNull((p) => p.id == providerId);
    final model = modelOf(modelId, config == null ? null : providerOf(config));
    return model == null ? null : (providerId: providerId, modelId: model);
  }

  /// The model [modelId] comes to on [provider]: itself, or where it is the
  /// provider's Default entry, the one the provider suggests.
  String? modelOf(String? modelId, LlmProvider? provider) =>
      modelId ?? (provider == null ? null : suggested(provider));
}

/// What this device can run, which every model setting asks of it.
class DeviceModels {
  const DeviceModels({this.serving = const [], this.cutsUtterances = true});

  /// Every provider that runs models here: the user's, this device's own and
  /// Apple's where it has it.
  final List<LlmProvider> serving;

  /// Whether it can cut the microphone into utterances, the whole ones a
  /// provider transcribes.
  final bool cutsUtterances;

  LlmProvider? provider(String? id) =>
      serving.firstWhereOrNull((p) => p.id == id);

  /// Whether [pick] can do [slot]'s job here. The one question every step of
  /// [ModelRoles] asks.
  bool serves(ModelSlot slot, ModelChoice pick) => model(slot, pick) != null;

  /// The model [pick] comes to for [slot]'s job here: the one it names, or
  /// for a provider's Default entry the one that provider suggests, where its
  /// provider runs here and serves it as the job asks. Null otherwise.
  ModelRef? model(ModelSlot slot, ModelChoice pick) {
    final provider = this.provider(pick.providerId);
    if (provider == null) return null;
    final id = slot.modelOf(pick.modelId, provider);
    if (id == null) return null;
    final info = modelInfoOf(provider.config, id);
    final models = provider.serve(id, info, host);
    // One nothing describes is taken for a chat model, as a picker takes it.
    final does = info == null && slot.chats
        ? models.any((m) => m is ChatModel)
        : models.any(slot.role.offers);
    return does ? (providerId: provider.id, modelId: id) : null;
  }

  /// Whether a model [provider] does not describe could do [role] here: what
  /// adding one by hand to a picker of [role] asks.
  bool mayServe(LlmProvider provider, ModelRole role) =>
      role.chat || provider.serve("", null, host).any(role.offers);

  /// What a provider serves its models with here.
  ModelHost get host => ModelHost.resolving(cutsUtterances: cutsUtterances);
}

/// Every model setting, and the one order each is answered in; see "The
/// model catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`.
class ModelRoles {
  const ModelRoles(this.slots);

  final List<ModelSlot> slots;

  /// The slot holding [keys].
  ModelSlot slotOf(ModelRoleKeys keys) =>
      slots.firstWhere((s) => s.keys == keys);

  /// [s] with each model setting as what answers it now, null where nothing
  /// does. For reading: the settings saved are the ones the user made.
  AppSettings resolve(AppSettings s, DeviceModels device) {
    final resolved = s.copy();
    final main = _answering(s, _chat, device);
    for (final slot in slots) {
      slot.assign(resolved, _answering(s, slot, device, main: main));
    }
    return resolved;
  }

  ModelSlot get _chat => slotOf(defaultRole);

  ModelChoice _answering(
    AppSettings s,
    ModelSlot slot,
    DeviceModels device, {
    ModelChoice? main,
  }) => switch (pickOf(s, slot, device)) {
    noModel => automatic(s, slot, device, main: main),
    modelOff => noModel,
    final picked => picked,
  };

  /// What answers [slot] while nothing it can use is picked: the first of
  /// [_candidates] that can do the job here ([DeviceModels.serves]), else
  /// nothing. [main] is what new chats run on, where it is known already.
  ModelChoice automatic(
    AppSettings s,
    ModelSlot slot,
    DeviceModels device, {
    ModelChoice? main,
  }) =>
      _candidates(
        s,
        slot,
        device,
        main,
      ).firstWhereOrNull((pick) => device.serves(slot, pick)) ??
      noModel;

  /// What Automatic tries for [slot], in order: the provider new chats run on,
  /// its own pick for the job and then, for a job a chat model does, new
  /// chats' model; each other provider's own pick, as Settings lists them;
  /// this device's.
  Iterable<ModelChoice> _candidates(
    AppSettings s,
    ModelSlot slot,
    DeviceModels device,
    ModelChoice? main,
  ) sync* {
    if (slot.keys != defaultRole) {
      final chats = main ?? _answering(s, _chat, device);
      if (device.provider(chats.providerId) case final provider?) {
        yield _suggestion(s, slot, provider);
        if (slot.chats) {
          if (device.model(_chat, chats) case final model?) yield model;
        }
      }
    }
    final listed = {for (final p in s.llmProviders) p.id};
    for (final provider in device.serving) {
      if (listed.contains(provider.id)) yield _suggestion(s, slot, provider);
    }
    for (final provider in device.serving) {
      if (!listed.contains(provider.id)) yield _suggestion(s, slot, provider);
    }
  }

  /// [provider]'s own pick for [slot]: its Default entry where Settings lists
  /// it, else the model it suggests by name, which is how a device's models
  /// are picked.
  ModelChoice _suggestion(
    AppSettings s,
    ModelSlot slot,
    LlmProvider provider,
  ) => s.llmProviders.any((p) => p.id == provider.id)
      ? (providerId: provider.id, modelId: null)
      : (providerId: provider.id, modelId: slot.suggested(provider));

  /// Puts back to Automatic each setting [gone] says names a model that is no
  /// longer there. Whether any did.
  bool drop(AppSettings s, bool Function(ModelSlot, ModelChoice) gone) {
    var dropped = false;
    for (final slot in slots) {
      final held = slot.of(s);
      if (held.providerId == null || !gone(slot, held)) continue;
      slot.assign(s, noModel);
      dropped = true;
    }
    return dropped;
  }

  /// What the user picked for [slot], nothing where it is not a model that
  /// can do the job here. Passed by rather than cleared: a system engine can
  /// be gone for one launch.
  ModelChoice pickOf(AppSettings s, ModelSlot slot, DeviceModels device) =>
      _here(slot, slot.of(s), device);

  /// A chat's own [pick], as [pickOf] reads a setting's.
  ModelChoice chatPickOf(ModelChoice pick, DeviceModels device) =>
      _here(_chat, pick, device);

  ModelChoice _here(ModelSlot slot, ModelChoice pick, DeviceModels device) =>
      pick == modelOff || pick.providerId == null || device.serves(slot, pick)
      ? pick
      : noModel;
}
