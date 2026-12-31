import "package:flutter/foundation.dart";

/// Something went wrong and the app carried on. [tag] is the layer, so a log
/// can be read by whoever it is sent to: keep it short and reuse the ones
/// already here.
///
/// **Nothing sensitive goes in one.** No secrets or keys, no message or file
/// contents, no prompt, no model output. A user pastes a log into an issue
/// without reading it; assume this one will be.
///
/// Not gated on the build: a release build is the one somebody is running when
/// they tell you it did not work. For volume rather than failure use
/// [logDetail].
///
/// [stack] is printed only where [error] is an [Error]: a bug, whose message
/// says nothing of where it was; an expected failure's already does.
void logFailure(String tag, String what, [Object? error, StackTrace? stack]) {
  debugPrint(error == null ? "[$tag] $what" : "[$tag] $what: $error");
  if (error is Error && stack != null) {
    debugPrintStack(stackTrace: stack, maxFrames: 12);
  }
}

/// The same, for what would drown a real log. [what] is a callback so a release
/// build allocates nothing: these run per line of a model server's output.
void logDetail(String tag, String Function() what) {
  if (kDebugMode) debugPrint("[$tag] ${what()}");
}
