import "dart:convert";

/// Decode a tool call's arguments JSON to a map, or null when missing, empty,
/// not an object or unparseable; the shared base of the per-tool arg parsers.
Map<String, dynamic>? decodeArgs(String? json) {
  if (json == null || json.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(json);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// Pull a non-empty string argument out of a tool call's JSON, or null; shared
/// by the agent and the UI so both parse the same way.
String? stringArg(String? json, String key) {
  final decoded = decodeArgs(json);
  if (decoded == null) return null;
  final value = decoded[key];
  return value is String && value.isNotEmpty ? value : null;
}

/// Pull an integer argument out of a tool call's JSON, or null; a number the
/// model writes as `1e3` is refused rather than rounded.
int? intArg(String? json, String key) {
  final decoded = decodeArgs(json);
  if (decoded == null) return null;
  final value = decoded[key];
  return value is int ? value : null;
}

bool boolArg(String? json, String key) => decodeArgs(json)?[key] == true;

String? callDescription(String? json) {
  final said = stringArg(json, "description")?.trim();
  return said == null || said.isEmpty ? null : said;
}
