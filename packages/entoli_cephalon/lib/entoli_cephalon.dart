import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/room/chat_room.dart" show RetryPolicy;
import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import "src/cephalon_api.g.dart";
import "src/channel_host.dart";
import "src/drivers/live_video_driver.dart";
import "src/drivers/screenshot_driver.dart";
import "src/executor.dart";
import "src/linux/linux_cephalon.dart";

/// What Cephalon reaches of this device: the desktop, the app's window, and
/// the shortcut. See lib/AGENTS.md.
class Cephalon {
  const Cephalon({required this.host, this.window, this.hotkey});

  final DesktopHost host;

  /// Null where [host] is not available.
  final CephalonWindow? window;
  final CephalonHotkey? hotkey;

  static const none = Cephalon(host: NoDesktop());
}

/// This platform's [Cephalon], made once by the app's `main`. Phones and the
/// web have none.
///
/// [describeShortcut] is the shortcut's name in the desktop's own settings,
/// which only Linux's portal shows.
Cephalon platformCephalon({required String Function() describeShortcut}) {
  if (kIsWeb) return Cephalon.none;
  final fallback = switch (defaultTargetPlatform) {
    TargetPlatform.macOS => "ctrl+alt+cmd+space",
    TargetPlatform.windows || TargetPlatform.linux => "ctrl+alt+space",
    _ => null,
  };
  if (fallback == null) return Cephalon.none;
  if (defaultTargetPlatform == TargetPlatform.linux) {
    final linux = LinuxCephalon.create(
      fallback: fallback,
      describeShortcut: describeShortcut,
    );
    if (linux == null) return Cephalon.none;
    return Cephalon(
      host: linux.host,
      window: linux.window,
      hotkey: linux.hotkey,
    );
  }
  final api = CephalonHostApi();
  final callbacks = CephalonCallbacks();
  return Cephalon(
    host: ChannelDesktopHost(
      api,
      callbacks,
      chordsTakeRealPointer: defaultTargetPlatform == TargetPlatform.windows,
    ),
    window: ChannelCephalonWindow(api),
    hotkey: ChannelHotkey(api, callbacks, fallback: fallback),
  );
}

/// What makes a driver for one session. The app's tests fake it.
class CephalonDrivers {
  const CephalonDrivers();

  /// A driver over any chat model that reads images: it asks for a picture,
  /// acts on it, and asks for the next.
  CephalonDriver screenshot({
    required DesktopHost host,
    required LlmClient client,
    required String model,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
    required RetryPolicy Function() retry,
  }) => ScreenshotDriver(
    client: client,
    model: model,
    vision: host,
    retry: retry,
    executor: CephalonExecutor(
      host,
      approve: approve,
      approveMode: approveMode,
    ),
  );

  /// A driver over a model that watches the desktop as live video, and hears
  /// the user over the same call.
  CephalonDriver live({
    required DesktopHost host,
    required LiveVideoLink link,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
  }) => LiveVideoDriver(
    link: link,
    vision: host,
    executor: CephalonExecutor(
      host,
      approve: approve,
      approveMode: approveMode,
    ),
  );
}
