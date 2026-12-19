import "dart:async";

import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";

import "keys.dart";
import "portal.dart";

/// The shortcut through the GlobalShortcuts portal. The desktop decides:
/// the shortcut asked for is only a preference, which the user confirms or
/// changes in the desktop's own dialog, and a desktop that remembers a
/// binding keeps it over a later preference.
class PortalHotkey implements CephalonHotkey {
  PortalHotkey(this._portal, {required this.fallback, required this.describe});

  final Portal _portal;

  @override
  final String fallback;

  /// What the desktop lists the shortcut as, in the user's language.
  final String Function() describe;

  static const _interface = "org.freedesktop.portal.GlobalShortcuts";
  static const _id = "focus-bar";

  PortalSession? _session;
  StreamSubscription<DBusSignal>? _signals;
  final _activated = StreamController<void>.broadcast();
  String? _token;

  @override
  Stream<void> get activated => _activated.stream;

  /// The activation token of the last press, once: what lets the window
  /// take focus on Wayland.
  String? takeActivationToken() {
    final token = _token;
    _token = null;
    return token;
  }

  @override
  Future<void> register(String shortcut) async {
    final trigger = Keys.trigger(shortcut);
    await unregister();
    // A session binds once, so each shortcut has a session of its own.
    final session = await _portal.createSession(_interface);
    _session = session;
    final owner = await _portal.owner();
    _signals = DBusSignalStream(
      _portal.bus,
      sender: owner,
      interface: _interface,
      name: "Activated",
      signature: DBusSignature("osta{sv}"),
    ).listen(_onActivated, onError: (_) {});
    try {
      final results = await _portal.request(_interface, "BindShortcuts", [
        session.path,
        DBusArray(DBusSignature("(sa{sv})"), [
          DBusStruct([
            const DBusString(_id),
            DBusDict.stringVariant({
              "description": DBusString(describe()),
              "preferred_trigger": DBusString(trigger),
            }),
          ]),
        ]),
        const DBusString(""),
      ]);
      final bound = results["shortcuts"]?.asArray() ?? const [];
      if (bound.isEmpty) throw StateError("The desktop bound no shortcut.");
    } catch (_) {
      await unregister();
      rethrow;
    }
  }

  void _onActivated(DBusSignal signal) {
    if (signal.values[0] != _session?.path) return;
    if (signal.values[1].asString() != _id) return;
    _token = signal.values[3]
        .asStringVariantDict()["activation_token"]
        ?.asString();
    _activated.add(null);
  }

  @override
  Future<void> unregister() async {
    await _signals?.cancel();
    _signals = null;
    final session = _session;
    _session = null;
    await session?.close();
  }
}
