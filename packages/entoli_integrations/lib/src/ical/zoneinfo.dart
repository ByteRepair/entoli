import "dart:io";
import "dart:typed_data";

import "package:timezone/data/latest_all.dart" as tzdata;
import "package:timezone/timezone.dart" as tz;

/// A time zone from the system's tz database (`/usr/share/zoneinfo`), read
/// from its TZif file: an event written in a zone other than the device's
/// says its times in that zone's wall clock, and Dart knows only the
/// device's own. The transitions the file lists, then its footer's rule for
/// every year after them, which a slim file relies on for all of today.
/// Where the system has no database (Windows), the copy the `timezone`
/// package carries.
class Zone {
  Zone._(this._transitions, this._offsets, this._rule) : _location = null;

  Zone._carried(tz.Location location)
    : _location = location,
      _transitions = const [],
      _offsets = const [],
      _rule = null;

  static const _root = "/usr/share/zoneinfo";
  static final _cache = <String, Zone?>{};

  /// UTC seconds of each transition, and the offset in seconds after it.
  final List<int> _transitions;
  final List<int> _offsets;
  final _PosixRule? _rule;
  final tz.Location? _location;

  static final _system = Directory(_root).existsSync();
  static final _database = () {
    tzdata.initializeTimeZones();
    return tz.timeZoneDatabase;
  }();

  /// The zone [tzid] names, or null where the database has none. Evolution
  /// writes Olson names, sometimes behind a prefix
  /// (`/freeassociation.sourceforge.net/Europe/London`): the longest tail
  /// the database knows wins.
  static Zone? named(String tzid) => _cache.putIfAbsent(tzid, () {
    final parts = tzid.split("/").where((p) => p.isNotEmpty).toList();
    if (!_system) {
      for (var i = 0; i < parts.length; i++) {
        final location = _database.locations[parts.sublist(i).join("/")];
        if (location != null) return Zone._carried(location);
      }
      return null;
    }
    for (var i = 0; i < parts.length; i++) {
      final file = File("$_root/${parts.sublist(i).join("/")}");
      if (file.existsSync()) {
        try {
          return _parse(file.readAsBytesSync());
        } on FormatException {
          return null;
        }
      }
    }
    return null;
  });

  /// The offset from UTC at the instant [utc].
  Duration offsetAt(DateTime utc) {
    if (_location case final location?) {
      return location.timeZone(utc.millisecondsSinceEpoch).offset;
    }
    final seconds = utc.millisecondsSinceEpoch ~/ 1000;
    final rule = _rule;
    if (rule != null &&
        (_transitions.isEmpty || seconds >= _transitions.last)) {
      return Duration(seconds: rule.offsetAt(utc.toUtc()));
    }
    var offset = _offsets.isEmpty ? 0 : _offsets.first;
    for (var i = 0; i < _transitions.length; i++) {
      if (_transitions[i] > seconds) break;
      offset = _offsets[i];
    }
    return Duration(seconds: offset);
  }

  /// The instant the wall time [wall] (a UTC `DateTime` read as a calendar
  /// value) is in this zone. A wall time a change skips or repeats lands on
  /// one side of it.
  DateTime instantOf(DateTime wall) {
    var guess = wall.subtract(offsetAt(wall));
    guess = wall.subtract(offsetAt(guess));
    return guess;
  }

  /// [instant] as this zone's wall time, held as a UTC `DateTime`.
  DateTime wallOf(DateTime instant) => instant.toUtc().add(offsetAt(instant));

  static Zone _parse(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    String magic(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
    if (bytes.length < 44 || magic(0) != "TZif") {
      throw const FormatException("not a TZif file");
    }
    final version = bytes[4];
    var (at, block) = _block(data, 0, 4);
    if (version >= 0x32) {
      // Version 2 repeats the data with 64-bit times, then the footer.
      if (magic(at) != "TZif") throw const FormatException("bad TZif v2");
      final (next, wide) = _block(data, at, 8);
      final footer = String.fromCharCodes(bytes.sublist(next)).trim();
      return Zone._(
        wide.transitions,
        wide.offsets,
        footer.isEmpty ? null : _PosixRule.tryParse(footer),
      );
    }
    return Zone._(block.transitions, block.offsets, null);
  }

  /// One header and its data, with [width]-byte times; answers where the
  /// next begins.
  static (int, ({List<int> transitions, List<int> offsets})) _block(
    ByteData data,
    int start,
    int width,
  ) {
    int count(int i) => data.getUint32(start + 20 + 4 * i);
    final isUt = count(0), isStd = count(1), leaps = count(2);
    final times = count(3), types = count(4), chars = count(5);
    var at = start + 44;
    final transitions = [
      for (var i = 0; i < times; i++)
        width == 8 ? data.getInt64(at + 8 * i) : data.getInt32(at + 4 * i),
    ];
    at += times * width;
    final indices = [for (var i = 0; i < times; i++) data.getUint8(at + i)];
    at += times;
    final typeOffsets = [
      for (var i = 0; i < types; i++) data.getInt32(at + 6 * i),
    ];
    at += types * 6 + chars + leaps * (width + 4) + isStd + isUt;
    return (
      at,
      (
        transitions: transitions,
        offsets: [for (final i in indices) typeOffsets[i]],
      ),
    );
  }
}

/// A POSIX TZ string's daylight rule, as a TZif footer writes it:
/// `CET-1CEST,M3.5.0,M10.5.0/3`. Only the `Mm.w.d` form, which is the one
/// the tz database writes.
class _PosixRule {
  _PosixRule(this.standard, this.daylight, this.start, this.end);

  /// Offsets east of UTC, in seconds; [daylight] null for a zone with none.
  final int standard;
  final int? daylight;
  final _Change? start;
  final _Change? end;

  static _PosixRule? tryParse(String text) {
    final match = RegExp(
      r"^(<[^>]+>|[A-Za-z]+)([-+]?[\d:]+)"
      r"(?:(<[^>]+>|[A-Za-z]+)([-+]?[\d:]+)?,(M[\d./:-]+),(M[\d./:-]+))?$",
    ).firstMatch(text);
    if (match == null) return null;
    final standard = -_seconds(match.group(2)!);
    if (match.group(3) == null) return _PosixRule(standard, null, null, null);
    final daylight = match.group(4) == null
        ? standard + 3600
        : -_seconds(match.group(4)!);
    final start = _Change.tryParse(match.group(5)!);
    final end = _Change.tryParse(match.group(6)!);
    if (start == null || end == null) return null;
    return _PosixRule(standard, daylight, start, end);
  }

  int offsetAt(DateTime utc) {
    final daylight = this.daylight;
    if (daylight == null) return standard;
    final year = utc.year;
    // The start is in standard time's wall clock, the end in daylight's.
    final begins = start!.on(year).subtract(Duration(seconds: standard));
    final ends = end!.on(year).subtract(Duration(seconds: daylight));
    final inside = begins.isBefore(ends)
        ? !utc.isBefore(begins) && utc.isBefore(ends)
        : !utc.isBefore(begins) || utc.isBefore(ends);
    return inside ? daylight : standard;
  }

  static int _seconds(String text) {
    final negative = text.startsWith("-");
    final parts = text.replaceAll(RegExp("^[-+]"), "").split(":");
    var seconds = 0;
    for (var i = 0; i < parts.length && i < 3; i++) {
      seconds += int.parse(parts[i]) * [3600, 60, 1][i];
    }
    return negative ? -seconds : seconds;
  }
}

/// `Mm.w.d[/time]`: day d (0 Sunday) of week w (5 the last) of month m.
class _Change {
  _Change(this.month, this.week, this.weekday, this.seconds);

  final int month;
  final int week;
  final int weekday;
  final int seconds;

  static _Change? tryParse(String text) {
    final match = RegExp(
      r"^M(\d+)\.(\d)\.(\d)(?:/([-+]?[\d:]+))?$",
    ).firstMatch(text);
    if (match == null) return null;
    return _Change(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      match.group(4) == null ? 7200 : _PosixRule._seconds(match.group(4)!),
    );
  }

  /// The wall time it happens in [year], held as a UTC `DateTime`.
  DateTime on(int year) {
    final first = DateTime.utc(year, month);
    // Dart's weekday is 1 Monday to 7 Sunday; POSIX's is 0 Sunday.
    var day = 1 + (weekday - first.weekday % 7 + 7) % 7 + 7 * (week - 1);
    final daysInMonth = DateTime.utc(year, month + 1, 0).day;
    while (day > daysInMonth) {
      day -= 7;
    }
    return DateTime.utc(year, month, day).add(Duration(seconds: seconds));
  }
}
