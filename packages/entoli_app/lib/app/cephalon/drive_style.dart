import "package:entoli_cephalon/entoli_cephalon.dart" show CephalonDrivers;
import "package:entoli_core/agent/desktop_classifier.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show HostedChatModel;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../model_role.dart";
import "../settings/model_roles.dart" show ModelSlot, classifierSlot;
import "../voice/dictation_models.dart" show dictationStart;
import "../voice/session_style.dart";
import "../voice/voice_dialogue.dart";
import "../voice/voice_models.dart";
import "../voice/voice_seat.dart";
import "cephalon_desktop.dart";
import "cephalon_dialogue.dart";
import "cephalon_slots.dart";

/// What one [CephalonStyle] is: the model it drives with, [M] once found,
/// and the driver it makes over it.
sealed class DriveStyle<M extends Model> extends SessionStyle<M> {
  const DriveStyle();

  static DriveStyle of(CephalonStyle style) => switch (style) {
    CephalonStyle.screenshots => const ScreenshotStyle(),
    CephalonStyle.live => const LiveStyle(),
  };

  @override
  Phrase get notReady => Phrase((tr) => tr.chat.cephalonIsNotSetUp);

  @override
  bool startsMuted(AppSettings settings) => settings.voiceTouchToSpeak;

  CephalonDriver driver(M model, Ref ref, CephalonApproval approve);

  @override
  CephalonDialogue over(M models, Ref ref, VoiceStage stage) {
    late final CephalonDialogue dialogue;
    return dialogue = CephalonDialogue(
      stage,
      driver(models, ref, (request) => dialogue.approve(request)),
      desktop: CephalonDesktop(ref.read(cephalonProvider)!),
      judge: () =>
          _approveMode(ref)() == ApproveMode.auto ? _classifier(ref) : null,
    );
  }
}

class ScreenshotStyle extends DriveStyle<HostedChatModel> {
  const ScreenshotStyle();

  @override
  String name(Translations tr) => tr.settings.cephalonScreenshots;

  @override
  String about(Translations tr) => tr.settings.cephalonScreenshotsAbout;

  @override
  List<ModelSlot> get slots => const [cephalonVisionSlot];

  @override
  HostedChatModel? found(SlotModels models) =>
      switch (models<HostedChatModel>(cephalonVisionSlot)) {
        final model? when ModelRole.vision.offers(model) => model,
        _ => null,
      };

  @override
  CephalonDriver driver(
    HostedChatModel model,
    Ref ref,
    CephalonApproval approve,
  ) => ref
      .read(cephalonDriversProvider)
      .screenshot(
        host: ref.read(cephalonProvider)!.host,
        client: model.client,
        model: model.ref.modelId,
        approve: approve,
        approveMode: _approveMode(ref),
        retry: () => ref.read(retryPolicyProvider),
        listen: () =>
            dictationStart(ref, context: () => null)?.call() ??
            (throw LiveFailure(Phrase((tr) => tr.chat.pickHowYouTalkAnd))),
        gaveUp: (steps) =>
            ref.read(translationProvider).chat.cephalonGaveUp(steps: steps),
      );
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
  DesktopVideoModel? found(SlotModels models) => models(cephalonVideoSlot);

  @override
  CephalonDriver driver(
    DesktopVideoModel model,
    Ref ref,
    CephalonApproval approve,
  ) => ref
      .read(cephalonDriversProvider)
      .live(
        host: ref.read(cephalonProvider)!.host,
        link: model.link(ref.read(liveDevicesProvider)),
        approve: approve,
        approveMode: _approveMode(ref),
      );
}

/// The agent's classifier model, judging by the desktop's rules too.
DesktopClassifier? _classifier(Ref ref) =>
    switch (runnableModels(ref)<HostedChatModel>(classifierSlot)) {
      final model? => DesktopClassifier(
        client: model.client,
        model: model.ref.modelId,
        context: model.info.context,
      ),
      null => null,
    };

/// Read at each action, so a change in Settings reaches the session running.
ApproveMode Function() _approveMode(Ref ref) =>
    () => ref.read(appSettingsProvider).cephalonApproveMode;

/// What makes a driver: `entoli_cephalon`'s, a fake in tests.
final cephalonDriversProvider = Provider<CephalonDrivers>(
  (ref) => const CephalonDrivers(),
);

/// What the system has granted Cephalon, asked again each time the app comes
/// back to the front: the user grants it in the system's settings.
final cephalonPermissionsProvider = FutureProvider<DesktopPermissions>((ref) {
  ref.watch(appResumesProvider);
  return ref.watch(cephalonProvider)?.host.permissions() ??
      const DesktopPermissions(screen: false, input: false);
});

/// Whether asking for Cephalon launches it: the style picked has its model,
/// and the system has granted what it needs. Otherwise Settings > Cephalon.
final cephalonReadyProvider = Provider<bool>((ref) {
  if (!ref.watch(cephalonAvailableProvider)) return false;
  final style = DriveStyle.of(
    ref.watch(appSettingsProvider.select((s) => s.cephalonStyle)),
  );
  return style.ready(ref) &&
      (ref.watch(cephalonPermissionsProvider).value?.all ?? false);
});

/// The session, where it is Cephalon driving the desktop now.
final runningCephalonProvider = Provider<SeatedVoice?>(
  (ref) => switch (ref.watch(voiceSeatProvider)) {
    final seated?
        when seated.session.style is DriveStyle && seated.state.isOn =>
      seated,
    _ => null,
  },
);
