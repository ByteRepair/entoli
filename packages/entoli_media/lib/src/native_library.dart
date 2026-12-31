import "dart:ffi";

import "package:entoli_core/model/log.dart";
import "package:entoli_shell/entoli_shell.dart" show BundledLibrary;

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

  /// The platform's shim; `ENTOLI_MEDIA_LIB` overrides it for local testing,
  /// `process` meaning the process itself. [environment] and [executable]
  /// are injectable for tests.
  static Future<NativeLocation?> locate({
    Map<String, String>? environment,
    String? executable,
  }) async {
    final path = await const BundledLibrary(
      "entoli_media",
      // Embedded by the Runner.
      apple: "EntoliMedia.framework/EntoliMedia",
      env: "ENTOLI_MEDIA_LIB",
    ).locate(environment: environment, executable: executable);
    if (path == null) return null;
    return NativeLocation(path == "process" ? null : path);
  }
}
