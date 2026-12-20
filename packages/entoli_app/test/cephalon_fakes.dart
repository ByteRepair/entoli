import "dart:async";

import "package:entoli_app/app/cephalon/drive_style.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_cephalon/entoli_cephalon.dart"
    show Cephalon, CephalonDrivers;
import "package:entoli_core/agent/llm/hosted_models.dart"
    show HostedChatModel, ModelHost;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/room/chat_room.dart" show RetryPolicy;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice.dart" show ListeningSession;
import "package:flutter/foundation.dart";

import "harness.dart";

/// A desktop that is there, with nothing on it.
class FakeDesktopHost implements DesktopHost {
  FakeDesktopHost({this.screen = true, this.input = true});

  bool screen;
  bool input;
  final requested = <DesktopPermission>[];
  int released = 0;

  @override
  final FakeGhost ghost = FakeGhost();

  @override
  Future<DesktopPermissions> permissions() async =>
      DesktopPermissions(screen: screen, input: input);

  @override
  Future<void> request(DesktopPermission permission) async =>
      requested.add(permission);

  @override
  Future<String?> describe(double x, double y) async => null;

  @override
  Future<void> releaseAll() async => released++;

  int ended = 0;

  @override
  Future<void> end() async => ended++;

  @override
  Future<List<DesktopDisplay>> displays() async => const [];

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) =>
      throw UnimplementedError();

  @override
  Stream<DesktopPicture> frames({
    int? display,
    int? maxWidth,
    double fps = 1,
  }) => const Stream.empty();

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) => throw UnimplementedError();

  @override
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async => false;
}

class FakeGhost implements GhostCursor {
  bool hidden = false;

  @override
  Future<void> show() async => hidden = false;

  @override
  Future<void> moveTo(
    double x,
    double y, {
    Duration over = Duration.zero,
  }) async {}

  @override
  Future<void> hide() async => hidden = true;
}

class FakeCephalonWindow implements CephalonWindow {
  bool inBar = false;
  double? height;
  int focused = 0;

  /// What entering the bar throws, as the native half would.
  Object? refuse;

  /// What entering the bar waits on, where set.
  Completer<void>? hold;

  @override
  Future<void> enterBar({required double height}) async {
    await hold?.future;
    if (refuse case final error?) throw error;
    inBar = true;
    this.height = height;
  }

  @override
  Future<void> leaveBar() async => inBar = false;

  @override
  Future<void> focusBar() async => focused++;
}

class FakeHotkey implements CephalonHotkey {
  String? registered;
  final presses = StreamController<void>.broadcast();

  /// What registering throws, as the native half would.
  Object? refuse;

  /// What registering waits on, where set.
  Completer<void>? hold;

  @override
  String get fallback => "ctrl+alt+space";

  @override
  Future<void> register(String shortcut) async {
    await hold?.future;
    if (refuse case final error?) throw error;
    registered = shortcut;
  }

  @override
  Future<void> unregister() async => registered = null;

  @override
  Stream<void> get activated => presses.stream;
}

/// A driver with no model behind it: [told] is what reached it, and [said]
/// what it says back.
class FakeCephalonDriver implements CephalonDriver {
  String? instructions;
  final told = <String>[];
  final reported = <String>[];
  var microphone = false;
  var closed = false;
  final said = StreamController<LiveEvent>();

  late CephalonApproval approve;
  late ApproveMode Function() approveMode;

  @override
  String get asking => told.join("\n");

  @override
  Stream<LiveEvent> get events => said.stream;

  @override
  ValueListenable<double>? get level => null;

  @override
  bool get canBeSpokenOver => true;

  @override
  Future<void> open(String instructions) async =>
      this.instructions = instructions;

  @override
  void tell(String text) {
    told.add(text);
    said.add(const Working(true));
  }

  /// The answer to a hand-off as it is made is not among [reported].
  @override
  void report(String result, {ToolCalled? to}) {
    if (to == null) reported.add(result);
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) => microphone = on;

  @override
  void hush() {}

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    unawaited(said.close());
  }
}

/// Hands every session [driver], whichever style asks.
class FakeCephalonDrivers extends CephalonDrivers {
  FakeCephalonDrivers(this.driver);

  final FakeCephalonDriver driver;

  @override
  CephalonDriver screenshot({
    required DesktopHost host,
    required LlmClient client,
    required String model,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
    required RetryPolicy Function() retry,
    required Future<ListeningSession> Function() listen,
    required String Function(int steps) gaveUp,
  }) => driver
    ..approve = approve
    ..approveMode = approveMode;

  @override
  CephalonDriver live({
    required DesktopHost host,
    required LiveVideoLink link,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
  }) => driver
    ..approve = approve
    ..approveMode = approveMode;
}

/// Google, its live model watching the desktop over no call at all.
class WatchingGoogle extends GoogleProvider implements DesktopVideoModel {
  WatchingGoogle(super._config);

  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) =>
      id == liveModel ? [this] : const [];

  @override
  ModelRef get ref => (providerId: id, modelId: liveModel);

  @override
  ModelInfo get info => ModelInfo(id: liveModel);

  @override
  LiveVideoLink link(LiveDevices devices) => LiveVideoLink(
    model: liveModel,
    endpoint: Uri.parse("wss://example.invalid/live"),
    devices: devices,
  );
}

/// Google, its every model answering through [judge].
class JudgingGoogle extends GoogleProvider {
  JudgingGoogle(this.judge)
    : super(GoogleProvider.preset.copyWith(id: "google"));

  final LlmClient judge;

  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) => [
    HostedChatModel(
      (providerId: "google", modelId: id),
      ModelInfo(id: id),
      () => judge,
    ),
  ];
}

/// The [Cephalon] over the fakes given.
Cephalon fakeCephalon(
  FakeDesktopHost host,
  FakeCephalonWindow window,
  FakeHotkey hotkey,
) => Cephalon(host: host, window: window, hotkey: hotkey);

/// Picks live video for [app]'s Cephalon, Google's live model watching.
Future<void> pickLiveCephalon(TestApp app) async {
  final config = GoogleProvider.preset.copyWith(id: "google");
  final google = WatchingGoogle(config);
  final settings = AppSettings(licenceAccepted: true, llmProviders: [config])
    ..cephalonStyle = CephalonStyle.live;
  settings.doc
    ..set(SettingKeys.cephalonVideoProviderId, "google")
    ..set(SettingKeys.cephalonVideoModelId, google.liveModel);
  await app.seedSettings(settings);
  app.backend.providers = () => [google];
}

/// Cephalon over [chatId], as its launch opens it.
Future<void> openCephalonOver(TestApp app, String? chatId) => app.container
    .read(voiceSeatProvider.notifier)
    .open(chatId, style: const LiveStyle());
