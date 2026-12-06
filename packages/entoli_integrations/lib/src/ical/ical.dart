/// Just enough of iCalendar (RFC 5545) for Evolution Data Server's events
/// and tasks: components read into properties and written back with every
/// property this does not understand kept as it came.
library;

/// One content line: `NAME;PARAM=value:value`.
class IcalProperty {
  IcalProperty(this.name, this.value, [Map<String, String>? params])
    : params = params ?? {};

  final String name;
  final Map<String, String> params;
  String value;

  static IcalProperty parse(String line) {
    final colon = _unquoted(line, ":");
    final head = colon < 0 ? line : line.substring(0, colon);
    final value = colon < 0 ? "" : line.substring(colon + 1);
    final parts = _split(head, ";");
    final params = <String, String>{};
    for (final part in parts.skip(1)) {
      final eq = part.indexOf("=");
      if (eq < 0) continue;
      params[part.substring(0, eq).toUpperCase()] = part
          .substring(eq + 1)
          .replaceAll('"', "");
    }
    return IcalProperty(parts.first.toUpperCase(), value, params);
  }

  String get line {
    final head = StringBuffer(name);
    params.forEach((key, value) {
      final quoted = value.contains(RegExp("[:;,]")) ? '"$value"' : value;
      head.write(";$key=$quoted");
    });
    return "$head:$value";
  }

  /// A TEXT value with its escapes undone.
  String get text => value
      .replaceAll(r"\n", "\n")
      .replaceAll(r"\N", "\n")
      .replaceAll(r"\,", ",")
      .replaceAll(r"\;", ";")
      .replaceAll(r"\\", r"\");

  static String escape(String text) => text
      .replaceAll(r"\", r"\\")
      .replaceAll(";", r"\;")
      .replaceAll(",", r"\,")
      .replaceAll("\n", r"\n");

  /// The index of the first [char] outside double quotes, or -1.
  static int _unquoted(String line, String char) {
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      if (line[i] == '"') quoted = !quoted;
      if (!quoted && line[i] == char) return i;
    }
    return -1;
  }

  static List<String> _split(String text, String char) {
    final parts = <String>[];
    var rest = text;
    while (true) {
      final at = _unquoted(rest, char);
      if (at < 0) return parts..add(rest);
      parts.add(rest.substring(0, at));
      rest = rest.substring(at + 1);
    }
  }
}

/// A `BEGIN:` … `END:` block: a VEVENT, a VTODO, a VALARM inside one.
class IcalComponent {
  IcalComponent(this.name, [List<IcalProperty>? properties])
    : properties = properties ?? [];

  final String name;
  final List<IcalProperty> properties;
  final List<IcalComponent> components = [];

  /// The first component in [text], unfolded. Evolution hands one component
  /// per string, sometimes wrapped in a VCALENDAR.
  static IcalComponent parse(String text) {
    final root = parseAll(text);
    if (root.name == "VCALENDAR") {
      return root.components.firstWhere(
        (c) => c.name == "VEVENT" || c.name == "VTODO",
        orElse: () => throw const FormatException("no event or task"),
      );
    }
    return root;
  }

  /// [text]'s outermost component, a VCALENDAR with all it holds where it
  /// is wrapped in one.
  static IcalComponent parseAll(String text) {
    final lines = text
        .replaceAll("\r\n", "\n")
        .replaceAll(RegExp("\n[ \t]"), "")
        .split("\n")
        .where((line) => line.isNotEmpty);
    final stack = <IcalComponent>[];
    IcalComponent? root;
    for (final line in lines) {
      final property = IcalProperty.parse(line);
      if (property.name == "BEGIN") {
        final component = IcalComponent(property.value.toUpperCase());
        if (stack.isEmpty) {
          root = component;
        } else {
          stack.last.components.add(component);
        }
        stack.add(component);
      } else if (property.name == "END") {
        if (stack.isNotEmpty) stack.removeLast();
      } else if (stack.isNotEmpty) {
        stack.last.properties.add(property);
      }
    }
    if (root == null) throw const FormatException("no iCalendar component");
    return root;
  }

  IcalProperty? operator [](String name) {
    for (final property in properties) {
      if (property.name == name) return property;
    }
    return null;
  }

  Iterable<IcalProperty> all(String name) =>
      properties.where((p) => p.name == name);

  /// Sets [name] to one property, or takes it away where [property] is null.
  void put(String name, IcalProperty? property) {
    final at = properties.indexWhere((p) => p.name == name);
    properties.removeWhere((p) => p.name == name);
    if (property == null) return;
    properties.insert(at < 0 ? properties.length : at, property);
  }

  void putText(String name, String? text) => put(
    name,
    text == null ? null : IcalProperty(name, IcalProperty.escape(text)),
  );

  IcalComponent copy() {
    final copy = IcalComponent(name, [
      for (final p in properties) IcalProperty(p.name, p.value, {...p.params}),
    ]);
    copy.components.addAll(components.map((c) => c.copy()));
    return copy;
  }

  /// Folded at 75 octets, as the format asks.
  String get text {
    final out = StringBuffer();
    void write(String line) {
      var rest = line;
      var first = true;
      while (rest.length > 74) {
        out.write("${first ? "" : " "}${rest.substring(0, 74)}\r\n");
        rest = rest.substring(74);
        first = false;
      }
      out.write("${first ? "" : " "}$rest\r\n");
    }

    write("BEGIN:$name");
    for (final property in properties) {
      write(property.line);
    }
    for (final component in components) {
      out.write(component.text);
    }
    write("END:$name");
    return out.toString();
  }
}

/// A DATE or DATE-TIME value as written: its wall time, and whether it was
/// UTC, in a zone, floating, or a whole day. The wall time is held in a UTC
/// `DateTime` used as a plain calendar value, never as an instant.
class IcalTime {
  const IcalTime(this.wall, {this.utc = false, this.zone, this.date = false});

  final DateTime wall;
  final bool utc;
  final String? zone;
  final bool date;

  static final _pattern = RegExp(
    r"^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$",
  );

  static IcalTime parse(IcalProperty property) {
    final v = property.value.trim();
    final match = _pattern.firstMatch(v);
    if (match == null) throw FormatException("not an iCalendar time: $v");
    int at(int i) => int.parse(match.group(i) ?? "0");
    return IcalTime(
      DateTime.utc(at(1), at(2), at(3), at(4), at(5), at(6)),
      utc: match.group(7) != null,
      zone: property.params["TZID"],
      date: match.group(4) == null,
    );
  }

  IcalTime withWall(DateTime wall) =>
      IcalTime(wall, utc: utc, zone: zone, date: date);

  /// The value as written, without its zone parameter.
  String get value {
    String two(int n) => n.toString().padLeft(2, "0");
    final d =
        "${wall.year.toString().padLeft(4, "0")}${two(wall.month)}"
        "${two(wall.day)}";
    if (date) return d;
    return "${d}T${two(wall.hour)}${two(wall.minute)}${two(wall.second)}"
        "${utc ? "Z" : ""}";
  }

  IcalProperty property(String name) => IcalProperty(name, value, {
    if (date) "VALUE": "DATE",
    if (zone != null && !utc && !date) "TZID": zone!,
  });
}
