import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";

import "keys.dart";
import "portal.dart";

/// A monitor the RemoteDesktop session shares, in compositor coordinates.
typedef _Stream = ({int node, int left, int top, int? width, int? height});

/// The user's one pointer and keyboard, through the RemoteDesktop portal.
/// Only an action approved for the real pointer comes here.
///
/// Absolute motion is given in a ScreenCast stream's coordinates, so the
/// session shares the monitors too; nothing reads the streams. The portal
/// asks the user once per app run: the restore token is kept in memory.
class RemotePointer {
  RemotePointer(this._portal);

  final Portal _portal;
  static const _remote = "org.freedesktop.portal.RemoteDesktop";
  static const _cast = "org.freedesktop.portal.ScreenCast";

  static const _keyboard = 1;
  static const _pointer = 2;
  static const _monitor = 1;
  static const _released = DBusUint32(0);
  static const _pressed = DBusUint32(1);

  /// Linux evdev codes.
  static const _buttons = {
    MouseButton.left: 0x110,
    MouseButton.right: 0x111,
    MouseButton.middle: 0x112,
  };

  ({PortalSession session, List<_Stream> streams})? _started;
  String? _restoreToken;
  final _heldButtons = <int>{};
  final _heldKeys = <int>[];

  Future<void> run(DesktopAction action) async {
    switch (action) {
      case PointerMove(:final x, :final y):
        await _move(x, y);
      case PointerButton(:final x, :final y, :final button, :final down):
        await _move(x, y);
        await _button(_buttons[button]!, down: down);
      case PointerClick(:final x, :final y, :final button, :final count):
        await _move(x, y);
        for (var i = 0; i < count; i++) {
          await _button(_buttons[button]!, down: true);
          await _button(_buttons[button]!, down: false);
        }
      case PointerScroll(:final x, :final y, :final dy, :final dx):
        await _move(x, y);
        if (dy != 0) {
          await _notify("NotifyPointerAxisDiscrete", [
            const DBusUint32(0),
            DBusInt32(dy),
          ]);
        }
        if (dx != 0) {
          await _notify("NotifyPointerAxisDiscrete", [
            const DBusUint32(1),
            DBusInt32(dx),
          ]);
        }
      case KeyPress(:final key, :final down):
        final keysyms = Keys.keysyms(key);
        if (down != false) {
          for (final keysym in keysyms) {
            await _key(keysym, down: true);
          }
        }
        if (down != true) {
          for (final keysym in keysyms.reversed) {
            await _key(keysym, down: false);
          }
        }
      case TypeText(:final text):
        for (final rune in text.runes) {
          await _key(Keys.keysymOf(rune), down: true);
          await _key(Keys.keysymOf(rune), down: false);
        }
    }
  }

  /// Lets go of what is held. Nothing is held without a session.
  Future<void> releaseAll() async {
    final buttons = [..._heldButtons];
    final keys = _heldKeys.reversed.toList();
    _heldButtons.clear();
    _heldKeys.clear();
    if (_started == null) return;
    try {
      for (final button in buttons) {
        await _notify("NotifyPointerButton", [DBusInt32(button), _released]);
      }
      for (final keysym in keys) {
        await _notify("NotifyKeyboardKeysym", [DBusInt32(keysym), _released]);
      }
    } on DBusMethodResponseException catch (_) {}
  }

  Future<void> close() async {
    final started = _started;
    _started = null;
    await started?.session.close();
  }

  Future<void> _move(double x, double y) async {
    final streams = (await _start()).streams;
    if (streams.isEmpty) throw StateError("The portal shared no monitor.");
    final stream = streams.firstWhere(
      (s) =>
          x >= s.left &&
          y >= s.top &&
          (s.width == null || x < s.left + s.width!) &&
          (s.height == null || y < s.top + s.height!),
      orElse: () => streams.first,
    );
    await _notify("NotifyPointerMotionAbsolute", [
      DBusUint32(stream.node),
      DBusDouble(x - stream.left),
      DBusDouble(y - stream.top),
    ]);
  }

  Future<void> _button(int code, {required bool down}) async {
    await _notify("NotifyPointerButton", [
      DBusInt32(code),
      down ? _pressed : _released,
    ]);
    if (down) {
      _heldButtons.add(code);
    } else {
      _heldButtons.remove(code);
    }
  }

  Future<void> _key(int keysym, {required bool down}) async {
    await _notify("NotifyKeyboardKeysym", [
      DBusInt32(keysym),
      down ? _pressed : _released,
    ]);
    if (down) {
      _heldKeys.add(keysym);
    } else {
      _heldKeys.remove(keysym);
    }
  }

  Future<void> _notify(String method, List<DBusValue> args) async {
    final session = (await _start()).session;
    try {
      await _portal.bus.callMethod(
        destination: Portal.name,
        path: Portal.path,
        interface: _remote,
        name: method,
        values: [session.path, DBusDict.stringVariant({}), ...args],
        replySignature: DBusSignature(""),
      );
    } on DBusMethodResponseException catch (_) {
      // The user may have ended the session; the next action starts one.
      _started = null;
      rethrow;
    }
  }

  Future<({PortalSession session, List<_Stream> streams})> _start() async {
    final started = _started;
    if (started != null) return started;
    final session = await _portal.createSession(_remote);
    try {
      await _portal.request(
        _remote,
        "SelectDevices",
        [session.path],
        {
          "types": const DBusUint32(_keyboard | _pointer),
          "persist_mode": const DBusUint32(2),
          if (_restoreToken != null)
            "restore_token": DBusString(_restoreToken!),
        },
      );
      // Persistence of the pair is the RemoteDesktop session's alone.
      await _portal.request(
        _cast,
        "SelectSources",
        [session.path],
        {
          "types": const DBusUint32(_monitor),
          "multiple": const DBusBoolean(true),
        },
      );
      final results = await _portal.request(_remote, "Start", [
        session.path,
        const DBusString(""),
      ]);
      // A token is good once; the next comes with each start.
      _restoreToken = results["restore_token"]?.asString();
      return _started = (session: session, streams: _streamsOf(results));
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  static List<_Stream> _streamsOf(Map<String, DBusValue> results) => [
    for (final stream in results["streams"]?.asArray() ?? const <DBusValue>[])
      () {
        final fields = stream.asStruct();
        final properties = fields[1].asStringVariantDict();
        final position = properties["position"]?.asStruct();
        final size = properties["size"]?.asStruct();
        return (
          node: fields[0].asUint32(),
          left: position?[0].asInt32() ?? 0,
          top: position?[1].asInt32() ?? 0,
          width: size?[0].asInt32(),
          height: size?[1].asInt32(),
        );
      }(),
  ];
}
