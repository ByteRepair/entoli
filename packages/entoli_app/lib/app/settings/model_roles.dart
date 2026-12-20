import "package:collection/collection.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart"
    show appleProviderId, isShortAskModel, localProviderId;
import "package:entoli_core/model/model_capability.dart" show ModelRef;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/voice_model.dart"
    show RecognitionModel, SpeechModel, voiceModelById;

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
  final String? Function(LlmProviderConfig) suggested;

  /// Whether a provider's own list of models names every one it has for
  /// this role. Not a voice model, which no endpoint lists.
  bool get listed => !role.voice;

  /// Whether a chat model answers it, so the chat's own can where its
  /// provider suggests nothing lighter.
  bool get chats => role.chat;

  /// Whether [provider] suggests a model for this role.
  bool suggestedBy(LlmProviderConfig provider) => suggested(provider) != null;

  ModelChoice of(AppSettings s) =>
      (providerId: s.doc.read(keys.provider), modelId: s.doc.read(keys.model));

  void assign(AppSettings s, ModelChoice choice) => assignRole(s, keys, choice);

  /// The model it comes to in [s], settings [ModelRoles.resolve] answered:
  /// the one it names, or for a provider's Default entry the one that
  /// provider suggests. Null where it comes to none.
  ModelRef? pick(AppSettings s) {
    final (:providerId, :modelId) = of(s);
    if (providerId == null) return null;
    final provider = s.llmProviders.firstWhereOrNull((p) => p.id == providerId);
    final model = modelId ?? (provider == null ? null : suggested(provider));
    return model == null ? null : (providerId: providerId, modelId: model);
  }
}

/// What this device brings to the model settings.
class DeviceModels {
  const DeviceModels({
    this.own = const {},
    this.cutsUtterances = true,
    this.installedText = const {},
    this.installedVoice = const {},
    this.hasApple = false,
  });

  /// Its model for each role it has one for: a downloaded one, else the
  /// system's.
  final Map<ModelRoleKeys, ModelChoice> own;

  /// Whether it can cut the microphone into utterances, the whole ones a
  /// provider transcribes (`ModelHost.cutsUtterances`).
  final bool cutsUtterances;

  /// The ids of the on-device text models on disk.
  final Set<String> installedText;

  /// The ids of the on-device voice models on disk, and of the system engines
  /// this device has.
  final Set<String> installedVoice;

  /// Whether Apple's on-device model is reachable here.
  final bool hasApple;

  /// Whether a provider the user set up can answer [role] here.
  bool providersAnswer(ModelRole role) =>
      cutsUtterances || role != ModelRole.transcription;

  /// Whether [choice], on one of the device's own providers, names a model it
  /// has for [slot].
  bool holds(ModelSlot slot, ModelChoice choice) => switch (choice.providerId) {
    localProviderId when slot.role.voice => _voiceHere(
      slot.role,
      choice.modelId,
    ),
    localProviderId => slot.chats && installedText.contains(choice.modelId),
    _ =>
      hasApple &&
          slot.role == ModelRole.shortAsk &&
          isShortAskModel(choice.providerId, choice.modelId),
  };

  /// Whether the on-device provider has voice model [id] to answer [role].
  bool _voiceHere(ModelRole role, String? id) {
    if (!installedVoice.contains(id)) return false;
    final model = voiceModelById(id);
    return switch (role) {
      ModelRole.transcription => model is RecognitionModel,
      ModelRole.speech => model is SpeechModel,
      _ => false,
    };
  }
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
    for (final slot in slots) {
      slot.assign(resolved, _answering(s, slot, device));
    }
    return resolved;
  }

  ModelChoice _answering(AppSettings s, ModelSlot slot, DeviceModels device) {
    final picked = pickOf(s, slot, device);
    if (picked == noModel) return automatic(s, slot, device);
    return picked == modelOff ? noModel : picked;
  }

  /// What answers [slot] while the user has picked nothing: the chat model's
  /// provider, then the others as they are listed, then this device.
  ModelChoice automatic(AppSettings s, ModelSlot slot, DeviceModels device) {
    final own = device.own[slot.keys];
    final providers = device.providersAnswer(slot.role)
        ? s.llmProviders
        : const <LlmProviderConfig>[];
    final chat = slotOf(defaultRole);
    if (slot.keys != chat.keys) {
      final main = _answering(s, chat, device);
      final provider = providers.firstWhereOrNull(
        (p) => p.id == main.providerId,
      );
      if (provider != null && slot.suggestedBy(provider)) {
        return (providerId: provider.id, modelId: null);
      }
      if (slot.chats) {
        final model =
            main.modelId ??
            (provider == null ? null : chat.suggested(provider));
        if (model != null) {
          return (providerId: main.providerId, modelId: model);
        }
      }
      // A chat on this device keeps the rest here too.
      if (own != null && _onDevice.contains(main.providerId)) return own;
    }
    final suggesting = providers.firstWhereOrNull(slot.suggestedBy);
    return suggesting != null
        ? (providerId: suggesting.id, modelId: null)
        : own ?? noModel;
  }

  static const _onDevice = {localProviderId, appleProviderId};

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

  /// What the user picked for [slot], nothing where it names a model this
  /// device does not have or a provider [s] does not. Passed by rather than
  /// cleared: a system engine can be gone for one launch.
  ModelChoice pickOf(AppSettings s, ModelSlot slot, DeviceModels device) {
    final held = slot.of(s);
    return isHere(s, slot, held, device) ? held : noModel;
  }

  /// Whether [pick], for [slot], names a model this device has or a provider
  /// [s] has. A chat's own pick is read for the chat model's slot.
  bool isHere(
    AppSettings s,
    ModelSlot slot,
    ModelChoice pick,
    DeviceModels device,
  ) =>
      pick == modelOff ||
      switch (pick.providerId) {
        null => true,
        localProviderId || appleProviderId => device.holds(slot, pick),
        final id =>
          device.providersAnswer(slot.role) &&
              s.llmProviders.any((p) => p.id == id),
      };
}
