import "../../model/formatting.dart" show nonBlank;

/// A call's arguments the model got wrong, worded for it to fix.
class ToolArgError implements Exception {
  const ToolArgError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A tool call's arguments, read by key, each read refusing what the schema
/// would not have let through, so a tool's `parse` is a list of reads.
class ToolArgs {
  const ToolArgs(this._json);

  final Map<String, dynamic> _json;

  bool has(String key) => _json[key] != null;

  /// Whether the call names [key] at all, null included: how a field is
  /// cleared rather than left alone.
  bool named(String key) => _json.containsKey(key);

  String? string(String key) {
    final value = _json[key];
    if (value == null) return null;
    if (value is! String) throw ToolArgError("`$key` is a string.");
    return nonBlank(value);
  }

  /// [key]'s string exactly as written, for content whose whitespace is
  /// part of it.
  String? verbatim(String key) {
    final value = _json[key];
    if (value == null) return null;
    if (value is! String) throw ToolArgError("`$key` is a string.");
    return value;
  }

  String requireString(String key) =>
      string(key) ?? (throw ToolArgError("Say `$key`."));

  int? integer(String key, {int? min, int? max}) {
    final value = _json[key];
    if (value == null) return null;
    if (value is! num || value != value.roundToDouble()) {
      throw ToolArgError("`$key` is a whole number.");
    }
    final whole = value.toInt();
    if ((min != null && whole < min) || (max != null && whole > max)) {
      throw ToolArgError("`$key` is from ${min ?? "any"} to ${max ?? "any"}.");
    }
    return whole;
  }

  bool? boolean(String key) {
    final value = _json[key];
    if (value == null) return null;
    if (value is! bool) throw ToolArgError("`$key` is true or false.");
    return value;
  }

  List<String> strings(String key) {
    final value = _json[key];
    if (value == null) return const [];
    if (value is String) return [value];
    if (value is! List || value.any((item) => item is! String)) {
      throw ToolArgError("`$key` is a list of strings.");
    }
    return [
      for (final item in value.cast<String>())
        if (item.trim().isNotEmpty) item.trim(),
    ];
  }

  List<int> integers(String key) {
    final value = _json[key];
    if (value == null) return const [];
    if (value is! List ||
        value.any((item) => item is! num || item != item.roundToDouble())) {
      throw ToolArgError("`$key` is a list of whole numbers.");
    }
    return [for (final item in value.cast<num>()) item.toInt()];
  }

  /// One of [values], by its name.
  T? choice<T extends Enum>(String key, List<T> values) {
    final name = string(key);
    return name == null ? null : _named(key, name, values);
  }

  /// Any of [values], each by its name.
  List<T> choices<T extends Enum>(String key, List<T> values) => [
    for (final name in strings(key)) _named(key, name, values),
  ];

  static T _named<T extends Enum>(String key, String name, List<T> values) {
    for (final value in values) {
      if (value.name.toLowerCase() == name.toLowerCase()) return value;
    }
    throw ToolArgError(
      "`$key` takes: ${values.map((v) => v.name).join(", ")}.",
    );
  }

  /// An ISO 8601 time or date, read as the device's local time where it
  /// names no offset.
  DateTime? time(String key) {
    final text = string(key);
    if (text == null) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      throw ToolArgError(
        "`$key` is an ISO 8601 date or time, like 2026-03-14T09:30.",
      );
    }
    return parsed.toLocal();
  }

  DateTime requireTime(String key) =>
      time(key) ?? (throw ToolArgError("Say `$key`."));
}

/// [time] as the model reads it: ISO 8601 in the device's local time, with
/// its offset, so the model need not know the device's zone to read it.
String wireTime(DateTime time) {
  final local = time.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? "-" : "+";
  final minutes = offset.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, "0");
  final stamp = local.toIso8601String().split(".").first;
  return "$stamp$sign${two(minutes ~/ 60)}:${two(minutes % 60)}";
}

/// [date] as a calendar date, for what has no time of day.
String wireDate(DateTime date) => date.toIso8601String().split("T").first;
