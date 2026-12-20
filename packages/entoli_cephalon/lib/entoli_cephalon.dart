import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/room/chat_room.dart" show RetryPolicy;
import "package:entoli_core/model/voice.dart" show ListeningSession;
import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import "src/cephalon.dart";
import "src/channel_host.dart";
import "src/drivers/live_video_driver.dart";
import "src/drivers/screenshot_driver.dart";
import "src/executor.dart";
import "src/linux/linux_cephalon.dart";

export "src/cephalon.dart";

/// This platform's [Cephalon], made once by the app's `main`. Null on phones
/// and the web, and on a Linux with no session bus.
///
/// [describeShortcut] is the shortcut's name in the desktop's own settings,
/// which only Linux's portal shows.
Cephalon? platformCephalon({required String Function() describeShortcut}) {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.macOS => channelCephalon(fallback: "ctrl+alt+cmd+space"),
    TargetPlatform.windows => channelCephalon(
      fallback: "ctrl+alt+space",
      chordsTakeRealPointer: true,
    ),
    TargetPlatform.linux => LinuxCephalon.create(
      fallback: "ctrl+alt+space",
      describeShortcut: describeShortcut,
    ),
    _ => null,
  };
}

/// What makes a driver for one session. The app's tests fake it.
class CephalonDrivers {
  const CephalonDrivers();

  /// A driver over any chat model that reads images: it asks for a picture,
  /// acts on it, and asks for the next. It hears through [listen].
  CephalonDriver screenshot({
    required DesktopHost host,
    required LlmClient client,
    required String model,
    required CephalonApproval approve,
    required ApproveMode Function() approveMode,
    required RetryPolicy Function() retry,
    required Future<ListeningSession> Function() listen,
    required String Function(int steps) gaveUp,
  }) => ScreenshotDriver(
    client: client,
    model: model,
    vision: host,
    retry: retry,
    listen: listen,
    gaveUp: gaveUp,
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
