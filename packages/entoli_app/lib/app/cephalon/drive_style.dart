import "package:entoli_cephalon/entoli_cephalon.dart"
    show liveVideoDriver, screenshotDriver;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../model_role.dart";
import "../settings/model_roles.dart" show ModelSlot;
import "../voice/voice_models.dart";
import "cephalon_slots.dart";

/// What one [CephalonStyle] is: the model it drives with, [M] once found,
/// and the driver it makes over it.
sealed class DriveStyle<M extends Model> {
  const DriveStyle();

  static DriveStyle of(CephalonStyle style) => switch (style) {
    CephalonStyle.screenshots => const ScreenshotStyle(),
    CephalonStyle.live => const LiveStyle(),
  };

  String name(Translations tr);
  String about(Translations tr);

  /// The model settings it drives with, which Settings > Cephalon draws.
  List<ModelSlot> get slots;

  /// Its model out of [models], null where it is missing. The one answer to
  /// what it needs, for [ready] and [driver] both.
  M? _found(SlotModels models);

  CephalonDriver? _over(M model, Ref ref, CephalonApproval approve);

  /// Whether its model is picked, and served on this platform.
  bool ready(Ref ref) => _found(watchedModels(ref)) != null;

  /// A driver for one session, not yet open. Null where it is not [ready].
  CephalonDriver? driver(Ref ref, CephalonApproval approve) =>
      switch (_found(runnableModels(ref))) {
        final model? => _over(model, ref, approve),
        null => null,
      };
}

class ScreenshotStyle extends DriveStyle<ChatModel> {
  const ScreenshotStyle();

  @override
  String name(Translations tr) => tr.settings.cephalonScreenshots;

  @override
  String about(Translations tr) => tr.settings.cephalonScreenshotsAbout;

  @override
  List<ModelSlot> get slots => const [cephalonVisionSlot];

  @override
  ChatModel? _found(SlotModels models) =>
      switch (models<ChatModel>(cephalonVisionSlot)) {
        final model? when ModelRole.vision.offers(model) => model,
        _ => null,
      };

  @override
  CephalonDriver? _over(ChatModel model, Ref ref, CephalonApproval approve) {
    final client = ref.read(cephalonClientProvider)(model.ref.providerId);
    if (client == null) return null;
    return ref
        .read(cephalonDriversProvider)
        .screenshot(
          host: ref.read(cephalonProvider).host,
          client: client,
          model: model.ref.modelId,
          approve: approve,
          approveMode: _approveMode(ref),
        );
  }
}

class LiveStyle extends DriveStyle<DesktopVideoModel> {
  const LiveStyle();

  @override
  String name(Translations tr) => tr.settings.cephalonLive;

  @override
  String about(Translations tr) => tr.settings.cephalonLiveAbout;

  @override
  List<ModelSlot> get slots => const [cephalonVideoSlot];

  @override
  DesktopVideoModel? _found(SlotModels models) => models(cephalonVideoSlot);

  @override
  CephalonDriver _over(
    DesktopVideoModel model,
    Ref ref,
    CephalonApproval approve,
  ) => ref
      .read(cephalonDriversProvider)
      .live(
        host: ref.read(cephalonProvider).host,
        link: model.link(ref.read(liveDevicesProvider)),
        approve: approve,
        approveMode: _approveMode(ref),
      );
}

/// Read at each action, so a change in Settings reaches the session running.
ApproveMode Function() _approveMode(Ref ref) =>
    () => ref.read(appSettingsProvider).cephalonApproveMode;

/// What makes a driver: `entoli_cephalon`'s, a fake in tests.
class CephalonDrivers {
  const CephalonDrivers();

  CephalonDriver screenshot({
    required DesktopHost host,
    required LlmClient client,
    required String model,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
  }) => screenshotDriver(
    host: host,
    client: client,
    model: model,
    approve: approve,
    approveMode: approveMode,
  );

  CephalonDriver live({
    required DesktopHost host,
    required LiveVideoLink link,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
  }) => liveVideoDriver(
    host: host,
    link: link,
    approve: approve,
    approveMode: approveMode,
  );
}

final cephalonDriversProvider = Provider<CephalonDrivers>(
  (ref) => const CephalonDrivers(),
);

/// A provider's client, by its id, for the screenshot driver. Its own
/// registry, looking keys up the way the backend's does: the backend hands
/// out models, not clients.
final cephalonClientProvider = Provider<LlmClient? Function(String providerId)>(
  (ref) {
    final registry = LlmRegistry(
      endpoints: () => ref.read(modelProvidersProvider),
      lookupEnv: (name) =>
          ref.read(appSettingsProvider).environment[name] ??
          ref.read(processEnvProvider)(name),
      lookupKey: ref.read(appSecretsProvider).providerKey,
    );
    return registry.clientFor;
  },
);

/// What the system has granted Cephalon, asked again by invalidating it:
/// the user grants it in the system's settings, outside the app.
final cephalonPermissionsProvider = FutureProvider<DesktopPermissions>(
  (ref) => ref.watch(cephalonProvider).host.permissions(),
);

/// Whether asking for Cephalon launches it: the style picked has its model,
/// and the system has granted what it needs. Otherwise Settings > Cephalon.
final cephalonReadyProvider = Provider<bool>((ref) {
  if (!ref.watch(cephalonProvider).host.available) return false;
  final style = DriveStyle.of(
    ref.watch(appSettingsProvider.select((s) => s.cephalonStyle)),
  );
  return style.ready(ref) &&
      (ref.watch(cephalonPermissionsProvider).value?.all ?? false);
});
