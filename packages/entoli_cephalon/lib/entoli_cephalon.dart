import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import "src/cephalon_api.g.dart";
import "src/channel_host.dart";
import "src/linux/linux_cephalon.dart";

export "src/drivers/drivers.dart" show liveVideoDriver, screenshotDriver;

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
    host: ChannelDesktopHost(api, callbacks),
    window: ChannelCephalonWindow(api),
    hotkey: ChannelHotkey(api, callbacks, fallback: fallback),
  );
}
