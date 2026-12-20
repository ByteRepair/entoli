import "dart:io";

import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:flutter/foundation.dart";

import "../cephalon.dart";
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
  LinuxCephalonWindow(
    this._native, {
    required this._staysOnTop,
    this._activationToken,
  });

  final LinuxBar _native;
  final bool _staysOnTop;
  final String? Function()? _activationToken;

  @override
  Future<void> enterBar({required double height}) => _native.enterBar(height);

  @override
  Future<void> leaveBar() => _native.leaveBar();

  @override
  Future<void> reveal() async {
    if (!_staysOnTop) await _native.focusBar();
  }

  @override
  Future<void> focusBar() => _native.focusBar(_activationToken?.call());
}

/// Linux's host, window and shortcut, over one session bus connection.
abstract final class LinuxCephalon {
  /// Null where there is no session bus to reach the portals by.
  static Cephalon? create({
    required String fallback,
    required String Function() describeShortcut,
  }) {
    final address = sessionBusAddress(Platform.environment);
    if (address == null) return null;
    final DBusClient session;
    try {
      session = DBusClient(DBusAddress(address));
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
    return Cephalon(
      host: LinuxDesktopHost(
        portal: portal,
        native: native,
        accessibility: onWayland(Platform.environment)
            ? null
            : Accessibility(session),
      ),
      window: LinuxCephalonWindow(
        native,
        staysOnTop: !onWayland(Platform.environment),
        activationToken: hotkey.takeActivationToken,
      ),
      hotkey: hotkey,
    );
  }

  /// Whether the desktop in [environment] is a Wayland one, whatever this
  /// app's own window is.
  @visibleForTesting
  static bool onWayland(Map<String, String> environment) =>
      environment["XDG_SESSION_TYPE"] == "wayland" ||
      (environment["WAYLAND_DISPLAY"] ?? "").isNotEmpty;

  /// The session bus's address in [environment], or null where its socket
  /// is not there. A client connects only on its first call, so this is
  /// the one check made up front. Only a socket file can be looked for;
  /// any other transport is taken on trust.
  @visibleForTesting
  static String? sessionBusAddress(Map<String, String> environment) {
    final given = environment["DBUS_SESSION_BUS_ADDRESS"];
    if (given == null || given.isEmpty) {
      // `DBusClient.session` would read `XDG_USER_DIR` here, not this.
      final runtime = environment["XDG_RUNTIME_DIR"];
      if (runtime == null || runtime.isEmpty) return null;
      return _exists("$runtime/bus") ? "unix:path=$runtime/bus" : null;
    }
    for (final entry in given.split(";")) {
      if (entry.isEmpty) continue;
      final path = _socketPath(entry);
      if (path == null || _exists(path)) return given;
    }
    return null;
  }

  /// The `path` of a `unix:` address [entry], null for any other.
  static String? _socketPath(String entry) {
    if (!entry.startsWith("unix:")) return null;
    for (final pair in entry.substring(5).split(",")) {
      if (!pair.startsWith("path=")) continue;
      try {
        return Uri.decodeComponent(pair.substring(5));
      } on ArgumentError catch (_) {
        return pair.substring(5);
      }
    }
    return null;
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
}
