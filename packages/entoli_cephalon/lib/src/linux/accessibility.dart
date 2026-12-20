import "dart:convert";
import "dart:io" show pid;

import "package:dbus/dbus.dart";

/// An object in the accessibility tree: its application's bus name and its
/// path there.
typedef AccessibleRef = ({String name, DBusObjectPath path});

/// AT-SPI, over the accessibility bus the session bus names: the element
/// under a point, clicked by its action or typed into as editable text.
/// Entoli's own windows are never a target: every application whose process
/// is this one is passed over.
class Accessibility {
  Accessibility(
    this._session, {
    this._bus,
    this._pidOf,
    int? ownPid,
    this.answerWithin = const Duration(seconds: 1),
  }) : _ownPid = ownPid ?? pid;

  final DBusClient _session;
  DBusClient? _bus;
  final Future<int?> Function(String name)? _pidOf;
  final int _ownPid;

  /// How long an application has to answer a call. One that has hung never
  /// would, and D-Bus sets no limit itself.
  final Duration answerWithin;
  static const _noReply = "org.freedesktop.DBus.Error.NoReply";

  /// [_isOurs] by bus name. A unique bus name is never reused.
  final _ours = <String, bool>{};

  static const _accessible = "org.a11y.atspi.Accessible";
  static const _component = "org.a11y.atspi.Component";
  static const _action = "org.a11y.atspi.Action";
  static const _text = "org.a11y.atspi.Text";
  static const _editable = "org.a11y.atspi.EditableText";
  static final AccessibleRef _desktop = (
    name: "org.a11y.atspi.Registry",
    path: DBusObjectPath("/org/a11y/atspi/accessible/root"),
  );
  static final _none = DBusObjectPath("/org/a11y/atspi/null");

  static const _stateActive = 1;
  static const _stateShowing = 25;

  /// Coordinates relative to the screen.
  static const _screen = DBusUint32(0);

  /// The names an action that clicks goes by, best first.
  static const _clicks = ["click", "press", "activate", "jump", "toggle"];

  DBusRemoteObject get _launcher => DBusRemoteObject(
    _session,
    name: "org.a11y.Bus",
    path: DBusObjectPath("/org/a11y/bus"),
  );

  /// Whether applications are told to expose their trees.
  Future<bool> enabled() async {
    try {
      final value = await _launcher.getProperty("org.a11y.Status", "IsEnabled");
      return value.asBoolean();
    } catch (_) {
      return false;
    }
  }

  /// Turns the trees on, where the launcher lets this app.
  Future<void> enable() async {
    try {
      await _launcher.setProperty(
        "org.a11y.Status",
        "IsEnabled",
        const DBusBoolean(true),
      );
    } on DBusMethodResponseException catch (_) {}
  }

  Future<DBusClient> _connect() async {
    final bus = _bus;
    if (bus != null) return bus;
    final reply = await _launcher.callMethod(
      "org.a11y.Bus",
      "GetAddress",
      const [],
      replySignature: DBusSignature("s"),
    );
    return _bus ??= DBusClient(
      DBusAddress(reply.returnValues.single.asString()),
    );
  }

  /// Clicks what is at ([x], [y]) through its action. False where nothing
  /// there has one.
  Future<bool> click(double x, double y) async {
    final target = await clickableAt(x, y);
    if (target == null) return false;
    return _done(
      _call(await _connect(), target.element, _action, "DoAction", [
        DBusInt32(target.action),
      ], "b"),
    );
  }

  /// What a click at ([x], [y]) lands on and the action that clicks it: the
  /// element there, or the nearest of its parents with one.
  Future<({AccessibleRef element, int action})?> clickableAt(
    double x,
    double y,
  ) async {
    final bus = await _connect();
    var element = await elementAt(x, y);
    for (var i = 0; element != null && i < 4; i++) {
      final action = await _clickAction(bus, element);
      if (action != null) return (element: element, action: action);
      element = await _parent(bus, element);
    }
    return null;
  }

  /// The editable text at ([x], [y]), null where what is there is not.
  Future<AccessibleRef?> editableAt(double x, double y) async {
    final element = await elementAt(x, y);
    if (element == null) return null;
    final interfaces = await _interfaces(await _connect(), element);
    return interfaces.contains(_editable) ? element : null;
  }

  /// The role and name of the element at ([x], [y]), and its application.
  Future<String?> describe(double x, double y) async {
    final element = await elementAt(x, y);
    if (element == null) return null;
    final bus = await _connect();
    final role = await _call(bus, element, _accessible, "GetRoleName", [], "s");
    final name = await _property(bus, element, _accessible, "Name");
    final app = await _property(
      bus,
      (name: element.name, path: _desktop.path),
      _accessible,
      "Name",
    );
    return '${role.single.asString()} "${name.asString()}" '
        "in ${app.asString()}";
  }

  /// Inserts [text] at the caret of the editable text at ([x], [y]). False
  /// where what is there is not editable.
  Future<bool> insertText(double x, double y, String text) async {
    final element = await editableAt(x, y);
    if (element == null) return false;
    final bus = await _connect();
    final interfaces = await _interfaces(bus, element);
    var position = 0;
    if (interfaces.contains(_text)) {
      position = (await _property(
        bus,
        element,
        _text,
        "CaretOffset",
      )).asInt32();
      if (position < 0) {
        position = (await _property(
          bus,
          element,
          _text,
          "CharacterCount",
        )).asInt32();
      }
    }
    // ATK takes the length in bytes.
    return _done(
      _call(bus, element, _editable, "InsertText", [
        DBusInt32(position),
        DBusString(text),
        DBusInt32(utf8.encode(text).length),
      ], "b"),
    );
  }

  /// Whether [call] did what it asked. One never answered counts, since the
  /// application has it: a button that opens a dialog may answer only once
  /// that closes, and another path would press it twice.
  static Future<bool> _done(Future<List<DBusValue>> call) async {
    try {
      return (await call).single.asBoolean();
    } on DBusMethodResponseException catch (e) {
      if (e.errorName == _noReply) return true;
      rethrow;
    }
  }

  /// The deepest element at ([x], [y]) in the windows showing, the active
  /// window first, of every application but this one.
  Future<AccessibleRef?> elementAt(double x, double y) async {
    final bus = await _connect();
    final apps = await Future.wait([
      for (final app in await _children(bus, _desktop)) _showing(bus, app),
    ]);
    final active = [for (final app in apps) ...app.active];
    final others = [for (final app in apps) ...app.others];
    final at = [DBusInt32(x.round()), DBusInt32(y.round()), _screen];
    for (final window in [...active, ...others]) {
      try {
        final inside = await _call(
          bus,
          window,
          _component,
          "Contains",
          at,
          "b",
        );
        if (inside.single.asBoolean()) return await _deepest(bus, window, at);
      } on DBusMethodResponseException catch (_) {}
    }
    return null;
  }

  /// [app]'s showing windows, split by whether they are active; none where
  /// [app] is this one.
  Future<({List<AccessibleRef> active, List<AccessibleRef> others})> _showing(
    DBusClient bus,
    AccessibleRef app,
  ) async {
    final active = <AccessibleRef>[];
    final others = <AccessibleRef>[];
    try {
      if (!await _isOurs(bus, app.name)) {
        for (final window in await _children(bus, app)) {
          final states = await _states(bus, window);
          if (!states.contains(_stateShowing)) continue;
          (states.contains(_stateActive) ? active : others).add(window);
        }
      }
    } on DBusMethodResponseException catch (_) {
      // An application that stopped answering.
    }
    return (active: active, others: others);
  }

  /// Where the process can not be told, the application is taken for this
  /// one's: a target must be shown not to be Entoli. Only answers are
  /// cached, so a failed lookup is tried again.
  Future<bool> _isOurs(DBusClient bus, String name) async {
    if (_ours[name] case final ours?) return ours;
    final int? owner;
    try {
      owner =
          await (_pidOf?.call(name) ?? bus.getConnectionUnixProcessId(name));
    } catch (_) {
      return true;
    }
    return _ours[name] = owner == null || owner == _ownPid;
  }

  Future<AccessibleRef> _deepest(
    DBusClient bus,
    AccessibleRef window,
    List<DBusValue> at,
  ) async {
    var current = window;
    for (var depth = 0; depth < 64; depth++) {
      final AccessibleRef next;
      try {
        final reply = await _call(
          bus,
          current,
          _component,
          "GetAccessibleAtPoint",
          at,
          "(so)",
        );
        next = _refOf(reply.single, current.name);
      } on DBusMethodResponseException catch (_) {
        break;
      }
      if (next.path == _none || next == current) break;
      current = next;
    }
    return current;
  }

  Future<int?> _clickAction(DBusClient bus, AccessibleRef element) async {
    if (!(await _interfaces(bus, element)).contains(_action)) return null;
    final reply = await _call(
      bus,
      element,
      _action,
      "GetActions",
      [],
      "a(sss)",
    );
    final names = [
      for (final action in reply.single.asArray())
        action.asStruct().first.asString().toLowerCase(),
    ];
    if (names.isEmpty) return null;
    for (final name in _clicks) {
      final index = names.indexOf(name);
      if (index >= 0) return index;
    }
    return 0;
  }

  Future<AccessibleRef?> _parent(DBusClient bus, AccessibleRef element) async {
    final value = await _property(bus, element, _accessible, "Parent");
    final parent = _refOf(value, element.name);
    return parent.path == _none || parent.path == _desktop.path ? null : parent;
  }

  Future<List<AccessibleRef>> _children(
    DBusClient bus,
    AccessibleRef parent,
  ) async {
    final reply = await _call(
      bus,
      parent,
      _accessible,
      "GetChildren",
      [],
      "a(so)",
    );
    return [
      for (final child in reply.single.asArray()) _refOf(child, parent.name),
    ];
  }

  Future<Set<int>> _states(DBusClient bus, AccessibleRef element) async {
    final reply = await _call(bus, element, _accessible, "GetState", [], "au");
    final words = reply.single.asUint32Array().toList();
    return {
      for (var i = 0; i < words.length; i++)
        for (var bit = 0; bit < 32; bit++)
          if (words[i] & (1 << bit) != 0) i * 32 + bit,
    };
  }

  Future<List<String>> _interfaces(
    DBusClient bus,
    AccessibleRef element,
  ) async {
    final reply = await _call(
      bus,
      element,
      _accessible,
      "GetInterfaces",
      [],
      "as",
    );
    return reply.single.asStringArray().toList();
  }

  DBusRemoteObject _object(DBusClient bus, AccessibleRef ref) =>
      DBusRemoteObject(bus, name: ref.name, path: ref.path);

  Future<List<DBusValue>> _call(
    DBusClient bus,
    AccessibleRef ref,
    String interface,
    String method,
    List<DBusValue> args,
    String reply,
  ) async => (await _answer(
    _object(
      bus,
      ref,
    ).callMethod(interface, method, args, replySignature: DBusSignature(reply)),
  )).returnValues;

  Future<DBusValue> _property(
    DBusClient bus,
    AccessibleRef ref,
    String interface,
    String name,
  ) => _answer(_object(bus, ref).getProperty(interface, name));

  /// [reply], failing as D-Bus's own timeout does where it does not come.
  Future<T> _answer<T>(Future<T> reply) => reply.timeout(
    answerWithin,
    onTimeout: () =>
        throw DBusMethodResponseException(DBusMethodErrorResponse(_noReply)),
  );

  /// A reference may leave its bus name empty for the application asked.
  static AccessibleRef _refOf(DBusValue value, String asked) {
    final fields = value.asStruct();
    final name = fields[0].asString();
    return (name: name.isEmpty ? asked : name, path: fields[1].asObjectPath());
  }
}
