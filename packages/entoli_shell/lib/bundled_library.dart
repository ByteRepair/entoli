import "dart:io";

import "package:path/path.dart" as p;

import "bundled_tools.dart";

/// Where each platform's build puts a native library the app ships, by one
/// layout for all of them: `lib<name>.so` in Android's native library
/// directory, `<name>.dll` beside the Windows exe, `lib<name>.so` in a `lib`
/// beside or above the Linux executable, and [apple] (a path inside the
/// app's Frameworks) on macOS, and on iOS too unless [ios] says otherwise.
class BundledLibrary {
  const BundledLibrary(
    this.name, {
    required this.apple,
    this.ios,
    required this.env,
  });

  final String name;
  final String apple;

  /// Where a library that is loose on macOS sits on iOS, which takes one
  /// only inside a framework.
  final String? ios;

  /// The variable whose value replaces the lookup, for local testing.
  final String env;

  /// The file, or null where the build put none; [env]'s value verbatim
  /// where it is set. [environment] and [executable] are injectable for tests.
  Future<String?> locate({
    Map<String, String>? environment,
    String? executable,
  }) async {
    final override = (environment ?? Platform.environment)[env];
    if (override != null && override.isNotEmpty) return override;
    final exeDir = p.dirname(executable ?? Platform.resolvedExecutable);
    final candidates = switch (Platform.operatingSystem) {
      "ios" => [p.join(exeDir, "Frameworks", ios ?? apple)],
      // The model host is a bundle four levels inside the app's Contents.
      "macos" => [
        p.join(exeDir, "..", "Frameworks", apple),
        p.join(exeDir, "..", "..", "..", "..", "Frameworks", apple),
      ],
      "android" => [
        if (await BundledTools.nativeLibraryDir() case final dir?)
          p.join(dir, "lib$name.so"),
      ],
      "windows" => [p.join(exeDir, "$name.dll")],
      "linux" => [
        p.join(exeDir, "lib", "lib$name.so"),
        p.join(exeDir, "..", "lib", "lib$name.so"),
        p.join(exeDir, "lib$name.so"),
      ],
      _ => const <String>[],
    };
    for (final candidate in candidates.map(p.normalize)) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }
}
