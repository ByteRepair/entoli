import "dart:ffi";
import "dart:io";

import "package:entoli_core/model/log.dart";
import "package:entoli_shell/entoli_shell.dart" show BundledTools;
import "package:path/path.dart" as p;

typedef SignalNative = Void Function(Uint64);
typedef SignalDart = void Function(int);

/// Where the shim lives: [path] is a file, or null for the process itself,
/// where the Apple builds link it statically.
class NativeLocation {
  const NativeLocation(this.path);
  final String? path;
}

/// The shim's function the UI isolate calls: cancelling one call id.
class NativeLibrary {
  NativeLibrary._(this.location, this.cancel);

  final NativeLocation location;
  final SignalDart cancel;

  /// The shim, located per platform; null where this platform has none.
  static Future<NativeLibrary?> open() async {
    final location = await locate();
    if (location == null) {
      logFailure("media", "no bundled media library on this platform");
      return null;
    }
    return openAt(location);
  }

  /// The shim at [location], loaded whether or not [locate] would have found
  /// it; null and logged where its file or a symbol cannot be loaded.
  static NativeLibrary? openAt(NativeLocation location) {
    try {
      final lib = location.path == null
          ? DynamicLibrary.process()
          : DynamicLibrary.open(location.path!);
      return NativeLibrary._(
        location,
        lib.lookupFunction<SignalNative, SignalDart>("entoli_media_cancel"),
      );
    } catch (e) {
      logFailure("media", "cannot load the bundled media library: $e");
      return null;
    }
  }

  /// The platform's shim; `ENTOLI_MEDIA_LIB` overrides it for local testing.
  /// [environment] and [executable] are injectable for tests.
  static Future<NativeLocation?> locate({
    Map<String, String>? environment,
    String? executable,
  }) async {
    final env = environment ?? Platform.environment;
    final override = env["ENTOLI_MEDIA_LIB"];
    if (override != null && override.isNotEmpty) {
      return NativeLocation(override == "process" ? null : override);
    }
    final exeDir = p.dirname(executable ?? Platform.resolvedExecutable);
    if (Platform.isIOS || Platform.isMacOS) {
      // EntoliMedia.framework is embedded by the Runner.
      final base = Platform.isIOS ? exeDir : p.join(exeDir, "..");
      final path = p.normalize(
        p.join(base, "Frameworks", "EntoliMedia.framework", "EntoliMedia"),
      );
      return File(path).existsSync() ? NativeLocation(path) : null;
    }
    if (Platform.isAndroid) {
      final dir = await BundledTools.nativeLibraryDir();
      if (dir == null) return null;
      final path = p.join(dir, "libentoli_media.so");
      return File(path).existsSync() ? NativeLocation(path) : null;
    }
    if (Platform.isWindows) {
      final path = p.join(exeDir, "entoli_media.dll");
      return File(path).existsSync() ? NativeLocation(path) : null;
    }
    if (Platform.isLinux) {
      for (final candidate in [
        p.normalize(p.join(exeDir, "lib", "libentoli_media.so")),
        p.normalize(p.join(exeDir, "..", "lib", "libentoli_media.so")),
        p.normalize(p.join(exeDir, "libentoli_media.so")),
      ]) {
        if (File(candidate).existsSync()) return NativeLocation(candidate);
      }
    }
    return null;
  }
}
