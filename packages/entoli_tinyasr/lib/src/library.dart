import "dart:ffi";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/model/log.dart";
import "package:entoli_shell/entoli_shell.dart" show BundledTools;
import "package:ffi/ffi.dart";
import "package:path/path.dart" as p;

import "events.dart";

/// A call the library refused, with the reason it gave.
class TinyAsrException implements Exception {
  const TinyAsrException(this.message);
  final String message;

  @override
  String toString() => message;
}

final class _Models extends Opaque {}

final class _Session extends Opaque {}

typedef _Err = Pointer<Utf8>;

/// The library's C API, as much of it as a live session uses.
class TinyAsrLibrary {
  TinyAsrLibrary._(DynamicLibrary lib)
    : _version = lib.lookupFunction<Uint32 Function(), int Function()>(
        "tinyasr_version",
      ),
      _loadFile = lib
          .lookupFunction<
            Pointer<_Models> Function(_Err, _Err, _Err, Size),
            Pointer<_Models> Function(_Err, _Err, _Err, int)
          >("tinyasr_load_file"),
      _free = lib
          .lookupFunction<
            Void Function(Pointer<_Models>),
            void Function(Pointer<_Models>)
          >("tinyasr_free"),
      _setThreads = lib
          .lookupFunction<
            Void Function(Pointer<_Models>, Uint32),
            void Function(Pointer<_Models>, int)
          >("tinyasr_set_threads"),
      _langCount = lib
          .lookupFunction<
            Uint32 Function(Pointer<_Models>),
            int Function(Pointer<_Models>)
          >("tinyasr_lang_count"),
      _lang = lib
          .lookupFunction<
            _Err Function(Pointer<_Models>, Uint32),
            _Err Function(Pointer<_Models>, int)
          >("tinyasr_lang"),
      _sessionNew = lib
          .lookupFunction<
            Pointer<_Session> Function(
              Pointer<_Models>,
              _Err,
              Pointer<Void>,
              Uint32,
              Int,
              _Err,
              Size,
            ),
            Pointer<_Session> Function(
              Pointer<_Models>,
              _Err,
              Pointer<Void>,
              int,
              int,
              _Err,
              int,
            )
          >("tinyasr_session_new"),
      _push = lib
          .lookupFunction<
            _Err Function(Pointer<_Session>, Pointer<Float>, Size),
            _Err Function(Pointer<_Session>, Pointer<Float>, int)
          >("tinyasr_session_push"),
      _finish = lib
          .lookupFunction<
            _Err Function(Pointer<_Session>),
            _Err Function(Pointer<_Session>)
          >("tinyasr_session_finish"),
      _sessionFree = lib
          .lookupFunction<
            Void Function(Pointer<_Session>),
            void Function(Pointer<_Session>)
          >("tinyasr_session_free");

  /// The API and the model format this binding and the catalog's packs were
  /// written against; another version may read them differently.
  static const apiVersion = 10;

  final int Function() _version;
  final Pointer<_Models> Function(_Err, _Err, _Err, int) _loadFile;
  final void Function(Pointer<_Models>) _free;
  final void Function(Pointer<_Models>, int) _setThreads;
  final int Function(Pointer<_Models>) _langCount;
  final _Err Function(Pointer<_Models>, int) _lang;
  final Pointer<_Session> Function(
    Pointer<_Models>,
    _Err,
    Pointer<Void>,
    int,
    int,
    _Err,
    int,
  )
  _sessionNew;
  final _Err Function(Pointer<_Session>, Pointer<Float>, int) _push;
  final _Err Function(Pointer<_Session>) _finish;
  final void Function(Pointer<_Session>) _sessionFree;

  /// The library at [path]; throws where it will not load, lacks a call, or
  /// is another version.
  static TinyAsrLibrary open(String path) {
    final TinyAsrLibrary lib;
    try {
      lib = TinyAsrLibrary._(DynamicLibrary.open(path));
    } on Object catch (e) {
      throw TinyAsrException("cannot load TinyASR at $path: $e");
    }
    final version = lib._version();
    if (version != apiVersion) {
      throw TinyAsrException(
        "TinyASR at $path is version $version, not $apiVersion",
      );
    }
    return lib;
  }

  /// The path of this platform's bundled library once it has opened at the
  /// version expected, or null and logged once where it is missing or will
  /// not; what the catalog's packs are offered on. Asked once: the build does
  /// not change while it runs.
  static Future<String?> find() => _found ??= _find();
  static Future<String?>? _found;

  static Future<String?> _find() async {
    final path = await locate();
    if (path == null) {
      logFailure("voice", "no bundled TinyASR library on this platform");
      return null;
    }
    try {
      open(path);
      return path;
    } on TinyAsrException catch (e) {
      logFailure("voice", "$e");
      return null;
    }
  }

  /// Where this platform's build puts it; `ENTOLI_TINYASR_LIB` overrides it.
  /// [environment] and [executable] are injectable for tests.
  static Future<String?> locate({
    Map<String, String>? environment,
    String? executable,
  }) async {
    final env = environment ?? Platform.environment;
    final override = env["ENTOLI_TINYASR_LIB"];
    if (override != null && override.isNotEmpty) return override;
    final exeDir = p.dirname(executable ?? Platform.resolvedExecutable);
    final candidates = switch (Platform.operatingSystem) {
      // The app's Frameworks, from the app or from the model host, which is a
      // bundle four levels inside the app's Contents.
      "macos" => [
        p.join(exeDir, "..", "Frameworks", "libtinyasr.dylib"),
        p.join(
          exeDir,
          "..",
          "..",
          "..",
          "..",
          "Frameworks",
          "libtinyasr.dylib",
        ),
      ],
      "android" => [
        if (await BundledTools.nativeLibraryDir() case final dir?)
          p.join(dir, "libtinyasr.so"),
      ],
      "windows" => [p.join(exeDir, "tinyasr.dll")],
      "linux" => [
        p.join(exeDir, "lib", "libtinyasr.so"),
        p.join(exeDir, "..", "lib", "libtinyasr.so"),
      ],
      _ => const <String>[],
    };
    for (final candidate in candidates.map(p.normalize)) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  /// A `.tzf` and Silero's VAD, read from disk, run on [threads] threads.
  TinyAsrModels load(String tzf, String vad, {required int threads}) {
    final models = _withError(
      (err, size) => using(
        (arena) => _loadFile(
          tzf.toNativeUtf8(allocator: arena),
          vad.toNativeUtf8(allocator: arena),
          err,
          size,
        ),
      ),
    );
    _setThreads(models, threads);
    return TinyAsrModels._(this, models);
  }

  static Pointer<T> _withError<T extends NativeType>(
    Pointer<T> Function(_Err err, int size) call,
  ) {
    const size = 512;
    final err = calloc<Uint8>(size).cast<Utf8>();
    try {
      final out = call(err, size);
      if (out == nullptr) throw TinyAsrException(err.toDartString());
      return out;
    } finally {
      calloc.free(err);
    }
  }
}

/// A loaded pack. Not thread-safe; [free] it before the library goes.
class TinyAsrModels {
  TinyAsrModels._(this._lib, this._models);

  final TinyAsrLibrary _lib;
  final Pointer<_Models> _models;

  /// The codes the file names, in its order: the pack's name split, plus any
  /// script variants (`uz-Cyrl`).
  List<String> get languages => [
    for (var i = 0; i < _lib._langCount(_models); i++)
      _lib._lang(_models, i).toDartString(),
  ];

  /// A live recognition in one of [languages].
  TinyAsrSession session(String language) {
    final session = TinyAsrLibrary._withError(
      (err, size) => using(
        (arena) => _lib._sessionNew(
          _models,
          language.toNativeUtf8(allocator: arena),
          nullptr,
          0,
          0,
          err,
          size,
        ),
      ),
    );
    return TinyAsrSession._(_lib, session);
  }

  void free() => _lib._free(_models);
}

/// One live recognition, fed 16 kHz mono samples. [free] it before its
/// models.
class TinyAsrSession {
  TinyAsrSession._(this._lib, this._session);

  /// What [push] takes: mono float samples at this rate, in [-1, 1].
  static const sampleRate = 16000;

  final TinyAsrLibrary _lib;
  final Pointer<_Session> _session;

  /// Reused between pushes, which are all one window long.
  Pointer<Float> _buffer = nullptr;
  int _capacity = 0;

  List<TinyAsrEvent> push(Float32List samples) {
    if (samples.length > _capacity) {
      if (_buffer != nullptr) calloc.free(_buffer);
      _buffer = calloc<Float>(samples.length);
      _capacity = samples.length;
    }
    _buffer.asTypedList(samples.length).setAll(0, samples);
    return _events(_lib._push(_session, _buffer, samples.length));
  }

  /// What is still open, said as final.
  List<TinyAsrEvent> finish() => _events(_lib._finish(_session));

  static List<TinyAsrEvent> _events(_Err json) =>
      json == nullptr ? const [] : TinyAsrEvent.parse(json.toDartString());

  void free() {
    _lib._sessionFree(_session);
    if (_buffer != nullptr) calloc.free(_buffer);
    _buffer = nullptr;
  }
}
