import "dart:convert";

import "../../model/log.dart";

/// One message of a live service, which sends its JSON as text or as bytes.
/// Null, and a line in the log, where it is not that.
Map<String, dynamic>? liveMessage(Object? frame) {
  try {
    final json = jsonDecode(frame is List<int> ? utf8.decode(frame) : "$frame");
    if (json is Map<String, dynamic>) return json;
  } on FormatException {
    // Falls through to the line below.
  }
  logFailure("voice", "a live message was not JSON");
  return null;
}
