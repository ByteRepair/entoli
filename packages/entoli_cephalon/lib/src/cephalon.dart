import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";

/// What Cephalon reaches of this device: the desktop, the app's window, and
/// the shortcut. See lib/AGENTS.md.
class Cephalon {
  const Cephalon({
    required this.host,
    required this.window,
    required this.hotkey,
  });

  final DesktopHost host;
  final CephalonWindow window;
  final CephalonHotkey hotkey;
}
