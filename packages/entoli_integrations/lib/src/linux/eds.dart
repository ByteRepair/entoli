import "package:dbus/dbus.dart";

import "../ical/ical.dart";
import "../ical/ical_calendar.dart";

extension on IcalKind {
  /// The source file's section that makes a source one.
  String get section => switch (this) {
    IcalKind.calendar => "Calendar",
    IcalKind.tasks => "Task List",
  };

  /// The factory's method that opens one.
  String get opener => switch (this) {
    IcalKind.calendar => "OpenCalendar",
    IcalKind.tasks => "OpenTaskList",
  };
}

/// Evolution Data Server over the session bus: GNOME's store of calendars
/// and task lists, which GNOME Calendar, Evolution and the online accounts
/// all share. Its sources are listed by the source registry, and one is
/// opened by the calendar factory, which starts its backend; the bus names
/// carry a version, and the newest each side offers is used.
class Eds implements IcalBooks {
  Eds([DBusClient? bus]) : _bus = bus ?? DBusClient.session();

  static const _prefix = "org.gnome.evolution.dataserver.";
  static const _sourceInterface = "${_prefix}Source";
  static const _calendarInterface = "${_prefix}Calendar";

  final DBusClient _bus;
  final _open = <String, Future<EdsBook>>{};
  Future<({String sources, String calendars, int version})?>? _names;

  /// Whether Evolution's servers are installed: KDE keeps its calendars
  /// elsewhere.
  Future<bool> available() async => await _serverNames() != null;

  Future<({String sources, String calendars, int version})?> _serverNames() =>
      _names ??= () async {
        final names = {
          ...await _bus.listNames(),
          ...await _bus.listActivatableNames(),
        };
        (String, int)? newest(String service) {
          (String, int)? best;
          final pattern = RegExp(
            "^${RegExp.escape("$_prefix$service")}(\\d+)\$",
          );
          for (final name in names) {
            final version = int.tryParse(
              pattern.firstMatch(name)?.group(1) ?? "",
            );
            if (version != null && (best == null || version > best.$2)) {
              best = (name, version);
            }
          }
          return best;
        }

        final sources = newest("Sources"), calendars = newest("Calendar");
        if (sources == null || calendars == null) return null;
        return (
          sources: sources.$1,
          calendars: calendars.$1,
          version: calendars.$2,
        );
      }();

  Future<({String sources, String calendars, int version})> _require() async =>
      await _serverNames() ??
      (throw StateError("Evolution Data Server is not installed."));

  /// The enabled sources of [kind], each with the account it belongs to.
  Future<List<IcalSource>> sources(IcalKind kind) async {
    final names = await _require();
    final reply = await _bus.callMethod(
      destination: names.sources,
      path: DBusObjectPath("/org/gnome/evolution/dataserver/SourceManager"),
      interface: "org.freedesktop.DBus.ObjectManager",
      name: "GetManagedObjects",
      replySignature: DBusSignature("a{oa{sa{sv}}}"),
    );
    final files = <String, Map<String, Map<String, String>>>{};
    for (final entry in reply.returnValues.single.asDict().entries) {
      final interfaces = entry.value.asDict();
      final source = interfaces[const DBusString(_sourceInterface)];
      if (source == null) continue;
      final properties = source.asStringVariantDict();
      final uid = properties["UID"]?.asString();
      final data = properties["Data"]?.asString();
      if (uid == null || data == null) continue;
      files[uid] = _keyFile(data);
    }
    return [
      for (final MapEntry(key: uid, value: file) in files.entries)
        if (file.containsKey(kind.section) &&
            file["Data Source"]?["Enabled"] != "false")
          IcalSource(
            uid: uid,
            name: file["Data Source"]?["DisplayName"] ?? uid,
            account:
                files[file["Data Source"]?["Parent"]]?["Data Source"]?["DisplayName"],
          ),
    ];
  }

  /// Every enabled source of [kind], opened.
  @override
  Future<List<EdsBook>> books(IcalKind kind) async => Future.wait([
    for (final source in await sources(kind)) open(source, kind),
  ]);

  /// The source of [kind] that [uid] names, opened, or null where there is
  /// none: one already open is not looked up again.
  @override
  Future<EdsBook?> book(IcalKind kind, String uid) async {
    if (_open[uid] case final opening?) {
      try {
        return await opening;
      } catch (_) {
        // Looked up afresh below.
      }
    }
    for (final source in await sources(kind)) {
      if (source.uid == uid) return open(source, kind);
    }
    return null;
  }

  /// [source] opened, once per process: the backend stays up while this
  /// connection holds it.
  Future<EdsBook> open(IcalSource source, IcalKind kind) async {
    final opening = _open[source.uid] ??= _openBook(source, kind);
    try {
      return await opening;
    } catch (_) {
      // A failed open is tried afresh next time.
      if (identical(_open[source.uid], opening)) _open.remove(source.uid);
      rethrow;
    }
  }

  Future<EdsBook> _openBook(IcalSource source, IcalKind kind) async {
    final names = await _require();
    final reply = await _bus.callMethod(
      destination: names.calendars,
      path: DBusObjectPath("/org/gnome/evolution/dataserver/CalendarFactory"),
      interface: "${_prefix}CalendarFactory",
      name: kind.opener,
      values: [DBusString(source.uid)],
      replySignature: DBusSignature("os"),
    );
    final object = DBusRemoteObject(
      _bus,
      name: reply.returnValues[1].asString(),
      path: reply.returnValues[0].asObjectPath(),
    );
    await object.callMethod(_calendarInterface, "Open", const []);
    final writable = (await object.getProperty(
      _calendarInterface,
      "Writable",
    )).asBoolean();
    return EdsBook._(source, object, writable, opFlags: names.version >= 8);
  }

  /// A GLib key file's groups and keys.
  static Map<String, Map<String, String>> _keyFile(String text) {
    final groups = <String, Map<String, String>>{};
    Map<String, String>? group;
    for (final raw in text.split("\n")) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith("#")) continue;
      if (line.startsWith("[") && line.endsWith("]")) {
        group = groups[line.substring(1, line.length - 1)] = {};
        continue;
      }
      final eq = line.indexOf("=");
      if (eq > 0 && group != null) {
        group[line.substring(0, eq).trim()] = line.substring(eq + 1).trim();
      }
    }
    return groups;
  }
}

/// One opened calendar or task list: its components, as iCalendar text.
class EdsBook implements IcalBook {
  EdsBook._(this.source, this._object, this.writable, {required this.opFlags});

  static const _interface = "org.gnome.evolution.dataserver.Calendar";

  @override
  final IcalSource source;
  final DBusRemoteObject _object;
  @override
  final bool writable;

  /// The newer interface takes a flags argument on every write.
  final bool opFlags;

  List<DBusValue> get _flags => opFlags ? const [DBusUint32(0)] : const [];

  @override
  Future<List<IcalComponent>> events(DateTime from, DateTime to) => objects(
    '(occur-in-time-range? (make-time "${utcStamp(from)}") '
    '(make-time "${utcStamp(to)}"))',
  );

  @override
  Future<List<IcalComponent>> todos() => objects("#t");

  /// The components an S-expression query matches: `#t` for all.
  Future<List<IcalComponent>> objects(String sexp) async {
    final reply = await _object.callMethod(_interface, "GetObjectList", [
      DBusString(sexp),
    ]);
    return [
      for (final ics in reply.returnValues.single.asStringArray())
        IcalComponent.parse(ics),
    ];
  }

  @override
  Future<IcalComponent> object(String uid, String rid) async {
    final reply = await _object.callMethod(_interface, "GetObject", [
      DBusString(uid),
      DBusString(rid),
    ]);
    return IcalComponent.parse(reply.returnValues.single.asString());
  }

  @override
  Future<String> create(IcalComponent component) async {
    _mustWrite();
    final reply = await _object.callMethod(_interface, "CreateObjects", [
      DBusArray.string([component.text]),
      ..._flags,
    ]);
    return reply.returnValues.single.asStringArray().first;
  }

  @override
  Future<void> modify(
    IcalComponent component, {
    required bool occurrence,
  }) async {
    _mustWrite();
    await _object.callMethod(_interface, "ModifyObjects", [
      DBusArray.string([component.text]),
      DBusString(_mod(occurrence)),
      ..._flags,
    ]);
  }

  @override
  Future<void> remove(
    String uid,
    String rid, {
    required bool occurrence,
  }) async {
    _mustWrite();
    await _object.callMethod(_interface, "RemoveObjects", [
      DBusArray(DBusSignature("(ss)"), [
        DBusStruct([DBusString(uid), DBusString(rid)]),
      ]),
      DBusString(_mod(occurrence)),
      ..._flags,
    ]);
  }

  /// Evolution's word for how much a change reaches.
  static String _mod(bool occurrence) => occurrence ? "this" : "all";

  void _mustWrite() {
    if (!writable) throw StateError("“${source.name}” is read-only.");
  }
}
