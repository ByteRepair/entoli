import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";

import "accessibility.dart";
import "linux_host.dart";
import "linux_native.dart";
import "portal.dart";
import "portal_hotkey.dart";

/// The main window as the bar, through the GTK half. On Wayland an app can
/// neither place its window nor keep it above others, so the bar is an
/// undecorated window of the bar's size wherever the compositor puts it;
/// on X11 it goes to the bottom centre and stays on top.
class LinuxCephalonWindow implements CephalonWindow {
  LinuxCephalonWindow(this._native, {this._activationToken});

  final LinuxNative _native;
  final String? Function()? _activationToken;

  @override
  Future<void> enterBar({required double height}) => _native.enterBar(height);

  @override
  Future<void> leaveBar() => _native.leaveBar();

  @override
  Future<void> focusBar() => _native.focusBar(_activationToken?.call());
}

/// Linux's host, window and shortcut, over one session bus connection.
class LinuxCephalon {
  LinuxCephalon._(this.host, this.window, this.hotkey);

  /// Null where there is no session bus to reach the portals by.
  static LinuxCephalon? create({
    required String fallback,
    required String Function() describeShortcut,
  }) {
    final DBusClient session;
    try {
      session = DBusClient.session();
    } catch (_) {
      return null;
    }
    final portal = Portal(session);
    final native = LinuxNative();
    final hotkey = PortalHotkey(
      portal,
      fallback: fallback,
      describe: describeShortcut,
    );
    return LinuxCephalon._(
      LinuxDesktopHost(
        portal: portal,
        native: native,
        accessibility: Accessibility(session),
      ),
      LinuxCephalonWindow(native, activationToken: hotkey.takeActivationToken),
      hotkey,
    );
  }

  final LinuxDesktopHost host;
  final LinuxCephalonWindow window;
  final PortalHotkey hotkey;
}
