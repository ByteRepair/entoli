import "dart:async";
import "dart:convert";
import "dart:isolate";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/media_tools.dart";

import "native_library.dart";
import "native_worker.dart";

/// The shim as [NativeTools] sees it: one call at a time, answered as the
/// shim's JSON, with the cancel flag raised and cleared from this isolate.
abstract interface class MediaWorker {
  Future<String> call(String op, String requestJson);
  void cancel();
  void reset();
  void close();
}

/// The worker isolate over the bundled shim: a long-lived isolate runs
/// [workerMain] and blocks on one call at a time, so a transcode or a page
/// render never blocks the UI isolate.
class IsolateWorker implements MediaWorker {
  IsolateWorker._(this._library, this._isolate, this._worker, this._replies);

  final NativeLibrary _library;
  final Isolate _isolate;
  final SendPort _worker;
  final ReceivePort _replies;
  final Map<int, Completer<String>> _pending = {};
  int _nextId = 0;
  bool _closed = false;

  /// The bundled shim, located per platform; null where this build has none.
  static Future<MediaWorker?> open() async {
    final library = await NativeLibrary.open();
    return library == null ? null : _start(library);
  }

  /// The shim at [location], for a local build or a host's own copy.
  static Future<MediaWorker?> openAt(NativeLocation location) async {
    final library = NativeLibrary.openAt(location);
    return library == null ? null : _start(library);
  }

  static Future<MediaWorker?> _start(NativeLibrary library) async {
    final ready = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(workerMain, [
        ready.sendPort,
        library.location.path,
      ], debugName: "entoli_media");
      final worker = await ready.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (worker is! SendPort) {
        logFailure("media", "the media worker did not start");
        isolate.kill(priority: Isolate.immediate);
        return null;
      }
      final replies = ReceivePort();
      return IsolateWorker._(library, isolate, worker, replies).._listen();
    } catch (e) {
      logFailure("media", "cannot start the media worker: $e");
      isolate?.kill(priority: Isolate.immediate);
      return null;
    } finally {
      ready.close();
    }
  }

  void _listen() {
    _replies.listen((message) {
      final list = message as List<Object?>;
      final id = list[0] as int;
      final completer = _pending.remove(id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(list[1] as String);
      }
    });
  }

  @override
  Future<String> call(String op, String requestJson) {
    if (_closed) {
      return Future.value(
        jsonEncode({"ok": false, "error": "The media library is closed."}),
      );
    }
    final id = _nextId++;
    final completer = Completer<String>();
    _pending[id] = completer;
    _worker.send([id, op, requestJson, _replies.sendPort]);
    return completer.future;
  }

  @override
  void cancel() => _library.cancel();

  @override
  void reset() => _library.reset();

  @override
  void close() {
    _closed = true;
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.complete(
          jsonEncode({"ok": false, "error": "The media library is closed."}),
        );
      }
    }
    _pending.clear();
  }
}

/// The bundled libraries behind all three core ports: one worker, one call at
/// a time, and the cancel flag shared with the UI isolate.
class NativeTools implements PdfTools, MediaTools, ImageTools {
  /// Over a worker of its own: the isolate over the bundled shim in a build,
  /// a fake in a test.
  NativeTools.over(this._worker);

  final MediaWorker _worker;

  /// The call the worker is running now, if any: a stop raises the native
  /// flag only for that one.
  _NativeCall? _active;

  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Opens the shim and starts its worker; null where this build has none, so
  /// the app runs and the media tools are not offered.
  static Future<NativeTools?> open() async {
    final worker = await IsolateWorker.open();
    return worker == null ? null : NativeTools.over(worker);
  }

  /// Opens the shim at an explicit [path] rather than the platform's: a local
  /// build, or a host that ships its own copy.
  static Future<NativeTools?> openAt(String path) async {
    final worker = await IsolateWorker.openAt(NativeLocation(path));
    return worker == null ? null : NativeTools.over(worker);
  }

  @override
  MediaCall call(String op, Map<String, Object?> args) =>
      _NativeCall(this, op, args);

  Future<MediaOutcome> _run(_NativeCall call) {
    final result = _queue.then((_) async {
      if (_closed) {
        return const MediaOutcome.failed("The media library is closed.");
      }
      if (call._cancelled) return const MediaOutcome.stopped();
      _worker.reset();
      if (call._cancelled) return const MediaOutcome.stopped();
      _active = call;
      try {
        final response = await _worker.call(call._op, jsonEncode(call._args));
        return decode(response);
      } finally {
        if (identical(_active, call)) _active = null;
      }
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _cancelNative() => _worker.cancel();

  /// Closes the worker and its library; calls in flight fail.
  void close() {
    _closed = true;
    _worker.close();
  }

  /// The shim's response as an outcome: its `result`, its `error`, or a stop.
  static MediaOutcome decode(String response) {
    try {
      final decoded = jsonDecode(response);
      if (decoded is! Map) {
        return const MediaOutcome.failed("The media library answered no JSON.");
      }
      if (decoded["ok"] == true) return MediaOutcome.ok(decoded["result"]);
      if (decoded["cancelled"] == true) return const MediaOutcome.stopped();
      final error = decoded["error"];
      return MediaOutcome.failed(
        error is String && error.isNotEmpty
            ? error
            : "The media library failed.",
      );
    } catch (e) {
      return const MediaOutcome.failed("The media library answered no JSON.");
    }
  }
}

class _NativeCall implements MediaCall {
  _NativeCall(this._tools, this._op, this._args);

  final NativeTools _tools;
  final String _op;
  final Map<String, Object?> _args;
  bool _cancelled = false;

  @override
  late final Future<MediaOutcome> outcome = _tools._run(this);

  @override
  void cancel() {
    _cancelled = true;
    if (identical(_tools._active, this)) _tools._cancelNative();
  }
}
