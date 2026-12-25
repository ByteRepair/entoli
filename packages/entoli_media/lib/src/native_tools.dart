import "dart:async";
import "dart:convert";
import "dart:ffi";
import "dart:isolate";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/media_tools.dart";
import "package:ffi/ffi.dart";

import "native_library.dart";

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

const _closedError = "The media library is closed.";

String _failedJson(String error) => jsonEncode({"ok": false, "error": error});

/// The shim as [NativeTools] sees it: one call at a time, answered as the
/// shim's JSON, with the cancel flag raised from this isolate.
abstract interface class MediaWorker {
  Future<String> call(String op, String requestJson);
  void cancel();
  void close();
}

/// The worker isolate over the bundled shim: it runs one call at a time, so a
/// transcode or a page render never blocks the UI isolate.
class IsolateWorker implements MediaWorker {
  IsolateWorker._(this._library, this._isolate, this._worker, this._replies);

  final NativeLibrary _library;
  final Isolate _isolate;
  final SendPort _worker;
  final ReceivePort _replies;
  Completer<String>? _pending;
  bool _closed = false;

  static Future<MediaWorker?> start(NativeLibrary library) async {
    final ready = ReceivePort();
    final replies = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        workerMain,
        [ready.sendPort, library.location.path],
        debugName: "entoli_media",
        onError: replies.sendPort,
        onExit: replies.sendPort,
      );
      final worker = await ready.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (worker is! SendPort) {
        logFailure("media", "the media worker did not start");
        isolate.kill(priority: Isolate.immediate);
        replies.close();
        return null;
      }
      return IsolateWorker._(library, isolate, worker, replies).._listen();
    } catch (e) {
      logFailure("media", "cannot start the media worker: $e");
      isolate?.kill(priority: Isolate.immediate);
      replies.close();
      return null;
    } finally {
      ready.close();
    }
  }

  void _listen() {
    _replies.listen((message) {
      if (message is String) {
        final pending = _pending;
        _pending = null;
        if (pending != null && !pending.isCompleted) pending.complete(message);
        return;
      }
      _closed = true;
      _failPending(
        message is List
            ? "The media worker failed: ${message.first}"
            : "The media worker exited.",
      );
    });
  }

  void _failPending(String error) {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(_failedJson(error));
    }
  }

  @override
  Future<String> call(String op, String requestJson) {
    if (_closed) return Future.value(_failedJson(_closedError));
    final completer = Completer<String>();
    _pending = completer;
    _worker.send([op, requestJson, _replies.sendPort]);
    return completer.future;
  }

  @override
  void cancel() => _library.cancel();

  @override
  void close() {
    _closed = true;
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
    _failPending(_closedError);
  }
}

/// The bundled libraries behind the core's `MediaPorts`: one worker, one call
/// at a time.
class NativeTools implements MediaPorts {
  NativeTools.over(this._worker);

  final MediaWorker _worker;
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Opens the shim at [path], or the platform's when null; null where this
  /// build has none.
  static Future<NativeTools?> open({String? path}) async {
    final library = path == null
        ? await NativeLibrary.open()
        : NativeLibrary.openAt(NativeLocation(path));
    if (library == null) return null;
    final worker = await IsolateWorker.start(library);
    return worker == null ? null : NativeTools.over(worker);
  }

  @override
  Future<MediaOutcome> call(String op, Map<String, Object?> args) {
    final result = _queue.then((_) async {
      if (_closed) return const MediaOutcome.failed(_closedError);
      return decode(await _worker.call(op, jsonEncode(args)));
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  void cancel() => _worker.cancel();

  @override
  void close() {
    _closed = true;
    _worker.close();
  }

  /// The shim's response as an outcome: its `result` or its `error`.
  static MediaOutcome decode(String response) {
    try {
      final decoded = jsonDecode(response);
      if (decoded is! Map) {
        return const MediaOutcome.failed("The media library answered no JSON.");
      }
      if (decoded["ok"] == true) return MediaOutcome.ok(decoded["result"]);
      final error = decoded["error"];
      return MediaOutcome.failed(
        error is String && error.isNotEmpty
            ? error
            : "The media library failed.",
      );
    } catch (_) {
      return const MediaOutcome.failed("The media library answered no JSON.");
    }
  }
}

/// The worker isolate's whole life: open the shim, answer requests one at a
/// time. A call blocks this isolate, never the UI's.
void workerMain(List<Object?> args) {
  final ready = args[0] as SendPort;
  final path = args[1] as String?;
  try {
    final lib = path == null
        ? DynamicLibrary.process()
        : DynamicLibrary.open(path);
    final call = lib.lookupFunction<CallNative, CallDart>("entoli_media_call");
    final free = lib.lookupFunction<FreeNative, FreeDart>("entoli_media_free");
    final receive = ReceivePort();
    ready.send(receive.sendPort);
    receive.listen((message) {
      final request = message as List<Object?>;
      final op = request[0] as String;
      final args = request[1] as String;
      final reply = request[2] as SendPort;
      reply.send(invoke(call, free, op, args));
    });
  } catch (_) {
    ready.send(null);
  }
}

/// One call through the shim, the response copied out before it is freed.
String invoke(CallDart call, FreeDart free, String op, String request) {
  final opPtr = op.toNativeUtf8();
  final requestPtr = request.toNativeUtf8();
  final out = calloc<Pointer<Utf8>>();
  try {
    call(opPtr, requestPtr, out);
    final response = out.value;
    if (response == nullptr) {
      return jsonEncode({
        "ok": false,
        "error": "The media library returned no response.",
      });
    }
    try {
      return response.toDartString();
    } finally {
      free(response);
    }
  } finally {
    calloc.free(opPtr);
    calloc.free(requestPtr);
    calloc.free(out);
  }
}
