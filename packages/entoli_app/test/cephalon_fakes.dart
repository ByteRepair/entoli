import "dart:async";

import "package:entoli_app/app/cephalon/drive_style.dart";
import "package:entoli_cephalon/entoli_cephalon.dart" show Cephalon;
import "package:entoli_core/agent/llm/hosted_models.dart" show ModelHost;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart" show LiveDevices;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter/services.dart" show PlatformException;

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
  bool get available => true;

  @override
  Future<DesktopPermissions> permissions() async =>
      DesktopPermissions(screen: screen, input: input);

  @override
  Future<void> request(DesktopPermission permission) async =>
      requested.add(permission);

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

  @override
  ({double x, double y})? get position => null;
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

  /// The shortcuts another app holds, refused as `taken`, which drops the
  /// one held as some systems do.
  final taken = <String>{};

  /// What registering waits on, where set.
  Completer<void>? hold;

  @override
  String get fallback => "ctrl+alt+space";

  @override
  Future<void> register(String shortcut) async {
    await hold?.future;
    if (refuse case final error?) throw error;
    if (taken.contains(shortcut)) {
      registered = null;
      throw PlatformException(code: "taken");
    }
    registered = shortcut;
  }

  @override
  Future<void> unregister() async => registered = null;

  @override
  Stream<void> get activated => presses.stream;
}

/// A driver with no model behind it: [told] is what reached it, and
/// [events] what it says back.
class FakeCephalonDriver implements CephalonDriver {
  FakeCephalonDriver({this.hears = true});

  @override
  final bool hears;

  String? instructions;
  final told = <String>[];
  bool microphone = false;
  bool stopped = false;
  bool closed = false;
  final said = StreamController<CephalonEvent>.broadcast();

  late CephalonApproval approve;
  late ApproveMode Function() approveMode;

  @override
  Future<void> open(String instructions) async =>
      this.instructions = instructions;

  @override
  void tell(String text) => told.add(text);

  final reported = <String>[];

  @override
  void report(String text) => reported.add(text);

  @override
  void setMicrophone(bool on) => microphone = on;

  @override
  Stream<CephalonEvent> get events => said.stream;

  @override
  Future<void> stop() async => stopped = true;

  @override
  Future<void> close() async => closed = true;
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

/// The [Cephalon] over the fakes given.
Cephalon fakeCephalon(
  FakeDesktopHost host,
  FakeCephalonWindow window,
  FakeHotkey hotkey,
) => Cephalon(host: host, window: window, hotkey: hotkey);
