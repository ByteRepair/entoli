import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";

import "keys.dart";
import "portal.dart";

/// A monitor the RemoteDesktop session shares, in compositor coordinates.
typedef _Stream = ({int node, int left, int top, int? width, int? height});

/// An action on the real pointer stopped by [RemotePointer.releaseAll] or
/// [RemotePointer.close] before it was all sent.
class RemotePointerStopped implements Exception {
  const RemotePointerStopped();

  @override
  String toString() => "stopped before the real pointer was used";
}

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

  /// Bumped by [releaseAll] and [close]; an action begun before then sends
  /// nothing more.
  int _stops = 0;

  /// Given to [start] and [run], has them stop at the next [releaseAll] or
  /// [close] after it was read.
  int get generation => _stops;

  /// Opens the session if none is open, which may wait on the user. Throws
  /// [RemotePointerStopped] where stopped since [since].
  Future<void> start([int? since]) async {
    final stop = since ?? _stops;
    await _start(stop);
    _check(stop);
  }

  /// Throws [RemotePointerStopped] where stopped since [since], before
  /// anything more is sent.
  Future<void> run(DesktopAction action, [int? since]) async {
    final stop = since ?? _stops;
    await start(stop);
    switch (action) {
      case PointerMove(:final x, :final y):
        await _move(x, y, stop);
      case PointerButton(:final x, :final y, :final button, :final down):
        await _move(x, y, stop);
        await _button(_buttons[button]!, down: down, stop: stop);
      case PointerClick(:final x, :final y, :final button, :final count):
        await _move(x, y, stop);
        for (var i = 0; i < count; i++) {
          await _button(_buttons[button]!, down: true, stop: stop);
          await _button(_buttons[button]!, down: false, stop: stop);
        }
      case PointerScroll(:final x, :final y, :final dy, :final dx):
        await _move(x, y, stop);
        if (dy != 0) {
          await _notify("NotifyPointerAxisDiscrete", [
            const DBusUint32(0),
            DBusInt32(dy),
          ], stop: stop);
        }
        if (dx != 0) {
          await _notify("NotifyPointerAxisDiscrete", [
            const DBusUint32(1),
            DBusInt32(dx),
          ], stop: stop);
        }
      case KeyPress(:final key, :final down):
        final keysyms = Keys.keysyms(key);
        if (down != false) {
          for (final keysym in keysyms) {
            await _key(keysym, down: true, stop: stop);
          }
        }
        if (down != true) {
          for (final keysym in keysyms.reversed) {
            await _key(keysym, down: false, stop: stop);
          }
        }
      case TypeText(:final text):
        for (final rune in text.runes) {
          await _key(Keys.keysymOf(rune), down: true, stop: stop);
          await _key(Keys.keysymOf(rune), down: false, stop: stop);
        }
    }
  }

  /// Lets go of what is held, and stops any action under way. Nothing is
  /// held without a session.
  Future<void> releaseAll() async {
    _stops++;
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
    } on DBusMethodResponseException catch (_) {
    } on StateError catch (_) {
      // The session ended meanwhile, and what it held with it.
    }
  }

  /// Ends the session, if any. A session still waiting on the user is
  /// closed once it answers.
  Future<void> close() async {
    _stops++;
    final started = _started;
    _started = null;
    await started?.session.close();
  }

  void _check(int stop) {
    if (_stops != stop) throw const RemotePointerStopped();
  }

  Future<void> _move(double x, double y, int stop) async {
    final streams = _started?.streams ?? const [];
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
    ], stop: stop);
  }

  // What is held is noted before it is sent, so a Stop while it is on its
  // way still lets go of it.
  Future<void> _button(
    int code, {
    required bool down,
    required int stop,
  }) async {
    _check(stop);
    if (down) {
      _heldButtons.add(code);
    } else {
      _heldButtons.remove(code);
    }
    await _notify("NotifyPointerButton", [
      DBusInt32(code),
      down ? _pressed : _released,
    ], stop: stop);
  }

  Future<void> _key(int keysym, {required bool down, required int stop}) async {
    _check(stop);
    if (down) {
      _heldKeys.add(keysym);
    } else {
      _heldKeys.remove(keysym);
    }
    await _notify("NotifyKeyboardKeysym", [
      DBusInt32(keysym),
      down ? _pressed : _released,
    ], stop: stop);
  }

  /// Sends [method] on the open session; with [stop], only if not stopped
  /// since.
  Future<void> _notify(String method, List<DBusValue> args, {int? stop}) async {
    if (stop != null) _check(stop);
    final session = _started?.session;
    if (session == null) throw StateError("No RemoteDesktop session.");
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
      if (identical(_started?.session, session)) _started = null;
      rethrow;
    }
  }

  Future<void> _start(int stop) async {
    if (_started != null) return;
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
      // Stopped or closed while the user was asked: the grant is not kept.
      _check(stop);
      _started = (session: session, streams: _streamsOf(results));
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
