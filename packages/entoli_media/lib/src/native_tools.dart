import "dart:async";
import "dart:convert";
import "dart:isolate";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/media_tools.dart";

import "native_library.dart";
import "native_worker.dart";

/// The bundled libraries behind all three core ports: one worker isolate,
/// one call at a time, and the cancel flag shared with the UI isolate.
class NativeTools implements PdfTools, MediaTools, ImageTools {
  NativeTools._(this._library, this._worker, this._replies);

  final NativeLibrary _library;
  final SendPort _worker;
  final ReceivePort _replies;
  final Map<int, Completer<String>> _pending = {};

  /// The call the worker is running now, if any: a stop raises the native
  /// flag only for that one.
  _NativeCall? _active;

  int _nextId = 0;
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Opens the shim and starts its worker; null where this build has none, so
  /// the app runs and the media tools are not offered.
  static Future<NativeTools?> open() async {
    final library = await NativeLibrary.open();
    if (library == null) return null;
    final ready = ReceivePort();
    try {
      await Isolate.spawn(workerMain, [
        ready.sendPort,
        library.location.path,
      ], debugName: "entoli_media");
      final worker = await ready.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (worker is! SendPort) {
        logFailure("media", "the media worker did not start");
        return null;
      }
      final replies = ReceivePort();
      final tools = NativeTools._(library, worker, replies).._listen();
      return tools;
    } catch (e) {
      logFailure("media", "cannot start the media worker: $e");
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
      if (completer == null) return;
      if (_active?._id == id) _active = null;
      if (completer.isCompleted) return;
      completer.complete(list[1] as String);
    });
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
      _library.reset();
      if (call._cancelled) return const MediaOutcome.stopped();
      final id = _nextId++;
      call._id = id;
      final completer = Completer<String>();
      _pending[id] = completer;
      _active = call;
      _worker.send([id, call._op, jsonEncode(call._args), _replies.sendPort]);
      final response = await completer.future;
      return decode(response);
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _cancelNative() => _library.cancel();

  /// Closes the worker and the library; calls in flight fail.
  void close() {
    _closed = true;
    _replies.close();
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
  int? _id;
  bool _cancelled = false;

  @override
  late final Future<MediaOutcome> outcome = _tools._run(this);

  @override
  void cancel() {
    _cancelled = true;
    if (identical(_tools._active, this)) _tools._cancelNative();
  }
}
