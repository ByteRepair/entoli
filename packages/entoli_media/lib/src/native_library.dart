import "dart:ffi";
import "dart:io";

import "package:entoli_core/model/log.dart";
import "package:entoli_shell/entoli_shell.dart" show BundledTools;
import "package:ffi/ffi.dart";
import "package:path/path.dart" as p;

typedef CallNative =
    Int32 Function(
      Pointer<Utf8> op,
      Pointer<Utf8> request,
      Pointer<Pointer<Utf8>> response,
    );
typedef CallDart =
    int Function(
      Pointer<Utf8> op,
      Pointer<Utf8> request,
      Pointer<Pointer<Utf8>> response,
    );

typedef FreeNative = Void Function(Pointer<Utf8> response);
typedef FreeDart = void Function(Pointer<Utf8> response);

typedef SignalNative = Void Function();
typedef SignalDart = void Function();

/// Where the shim lives: [path] is a file to open, or null for the process
/// itself, where the Apple builds link it statically.
class NativeLocation {
  const NativeLocation(this.path);
  final String? path;
}

/// The shim's functions the UI isolate calls: the cancel flag, set while a
/// worker isolate is blocked inside a long call.
class NativeLibrary {
  NativeLibrary._(this.location, this.call, this.free, this.cancel, this.reset);

  final NativeLocation location;
  final CallDart call;
  final FreeDart free;
  final SignalDart cancel;
  final SignalDart reset;

  static NativeLibrary? _cached;
  static Future<NativeLibrary?>? _opening;

  /// The shim, opened once; null where this platform has none, logged.
  static Future<NativeLibrary?> open() {
    if (_cached != null) return Future.value(_cached);
    return _opening ??= _open().then((library) {
      _cached = library;
      return library;
    });
  }

  static Future<NativeLibrary?> _open() async {
    final location = await locate();
    if (location == null) {
      logFailure("media", "no bundled media library on this platform");
      return null;
    }
    try {
      final lib = location.path == null
          ? DynamicLibrary.process()
          : DynamicLibrary.open(location.path!);
      return NativeLibrary._(
        location,
        lib.lookupFunction<CallNative, CallDart>("entoli_media_call"),
        lib.lookupFunction<FreeNative, FreeDart>("entoli_media_free"),
        lib.lookupFunction<SignalNative, SignalDart>("entoli_media_cancel"),
        lib.lookupFunction<SignalNative, SignalDart>(
          "entoli_media_reset_cancel",
        ),
      );
    } catch (e) {
      logFailure("media", "cannot load the bundled media library: $e");
      return null;
    }
  }

  /// The platform's shim; `ENTOLI_MEDIA_LIB` overrides it for local testing.
  static Future<NativeLocation?> locate() async {
    final override = Platform.environment["ENTOLI_MEDIA_LIB"];
    if (override != null && override.isNotEmpty) {
      return NativeLocation(override == "process" ? null : override);
    }
    final exeDir = p.dirname(Platform.resolvedExecutable);
    if (Platform.isIOS || Platform.isMacOS) {
      // EntoliMedia.framework is embedded by the Runner; the shim and PDFium
      // and ImageMagick are inside it, FFmpeg's dylibs in its Frameworks/.
      final path = Platform.isIOS
          ? p.join(exeDir, "Frameworks", "EntoliMedia.framework", "EntoliMedia")
          : p.join(
              exeDir,
              "..",
              "Frameworks",
              "EntoliMedia.framework",
              "EntoliMedia",
            );
      if (File(path).existsSync()) return NativeLocation(path);
      return null;
    }
    if (Platform.isAndroid) {
      final dir = await BundledTools.nativeLibraryDir();
      return dir == null
          ? null
          : NativeLocation(p.join(dir, "libentoli_media.so"));
    }
    final dir = p.dirname(Platform.resolvedExecutable);
    if (Platform.isWindows) {
      return NativeLocation(p.join(dir, "entoli_media.dll"));
    }
    if (Platform.isLinux) {
      for (final candidate in [
        p.join(dir, "lib", "libentoli_media.so"),
        p.join(dir, "..", "lib", "libentoli_media.so"),
        p.join(dir, "libentoli_media.so"),
      ]) {
        if (File(candidate).existsSync()) return NativeLocation(candidate);
      }
    }
    return null;
  }
}
