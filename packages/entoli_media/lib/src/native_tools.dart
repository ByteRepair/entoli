import "dart:async";
import "dart:convert";
import "dart:ffi";
import "dart:isolate";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/media_tools.dart";
import "package:ffi/ffi.dart";

import "native_library.dart";
import "staging.dart";

typedef CallNative =
    Int32 Function(
      Uint64 callId,
      Pointer<Utf8> op,
      Pointer<Utf8> request,
      Pointer<Pointer<Utf8>> response,
    );
typedef CallDart =
    int Function(
      int callId,
      Pointer<Utf8> op,
      Pointer<Utf8> request,
      Pointer<Pointer<Utf8>> response,
    );

typedef FreeNative = Void Function(Pointer<Utf8> response);
typedef FreeDart = void Function(Pointer<Utf8> response);

const _closedError = "The media library is closed.";
const _busyError = "The media worker is busy.";
const _stoppedError = "Stopped.";

String _failedJson(String error) => jsonEncode({"ok": false, "error": error});

/// The shim as [NativeTools] sees it: one call at a time, answered as the
/// shim's JSON, with cancellation addressed by call id.
abstract interface class MediaWorker {
  Future<String> call(int callId, String op, String requestJson);
  void cancel(int callId);
  void close();
}

/// The worker isolate over the bundled shim: it runs one call at a time, so a
/// transcode or a page render never blocks the UI isolate.
class IsolateWorker implements MediaWorker {
  IsolateWorker._(this._library);

  final NativeLibrary _library;
  Isolate? _isolate;
  SendPort? _worker;
  ReceivePort? _replies;
  Completer<String>? _pending;
  bool _closed = false;
  bool _dead = false;
  Future<bool>? _respawning;

  static Future<MediaWorker?> start(NativeLibrary library) async {
    final worker = IsolateWorker._(library);
    return await worker._spawn() ? worker : null;
  }

  Future<bool> _spawn() async {
    final ready = ReceivePort();
    final replies = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        workerMain,
        [ready.sendPort, _library.location.path],
        debugName: "entoli_media",
        onError: replies.sendPort,
        onExit: replies.sendPort,
      );
      final send = await ready.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (send is! SendPort) {
        logFailure("media", "the media worker did not start");
        isolate.kill(priority: Isolate.immediate);
        replies.close();
        return false;
      }
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        replies.close();
        return false;
      }
      final old = _replies;
      _isolate = isolate;
      _worker = send;
      _replies = replies;
      _dead = false;
      old?.close();
      _listen(replies);
      return true;
    } catch (e) {
      logFailure("media", "cannot start the media worker: $e");
      isolate?.kill(priority: Isolate.immediate);
      replies.close();
      return false;
    } finally {
      ready.close();
    }
  }

  void _listen(ReceivePort replies) {
    replies.listen((message) {
      // A late error or exit from a replaced worker must not kill its
      // successor.
      if (!identical(replies, _replies)) return;
      if (message is String) {
        final pending = _pending;
        _pending = null;
        if (pending != null && !pending.isCompleted) pending.complete(message);
        return;
      }
      if (_dead) return;
      _dead = true;
      final error = message is List
          ? "The media worker failed: ${message.first}"
          : "The media worker exited.";
      logFailure("media", error);
      _failPending(error);
    });
  }

  void _failPending(String error) {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(_failedJson(error));
    }
  }

  Future<bool> _reopen() {
    final existing = _respawning;
    if (existing != null) return existing;
    final future = _spawn();
    _respawning = future;
    return future.whenComplete(() => _respawning = null);
  }

  @override
  Future<String> call(int callId, String op, String requestJson) async {
    if (_closed) return _failedJson(_closedError);
    if (_pending != null) return _failedJson(_busyError);
    if (_dead || _worker == null || _replies == null) {
      if (!await _reopen()) {
        return _failedJson(
          _closed ? _closedError : "The media worker did not start.",
        );
      }
    }
    if (_closed) return _failedJson(_closedError);
    if (_pending != null) return _failedJson(_busyError);
    final worker = _worker;
    final replies = _replies;
    if (worker == null || replies == null) {
      return _failedJson("The media worker did not start.");
    }
    final completer = Completer<String>();
    _pending = completer;
    try {
      worker.send([callId, op, requestJson, replies.sendPort]);
    } catch (e) {
      _pending = null;
      _dead = true;
      logFailure("media", "cannot send to the media worker: $e");
      return _failedJson("The media worker failed: $e");
    }
    return completer.future;
  }

  @override
  void cancel(int callId) => _library.cancel(callId);

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    final replies = _replies;
    _replies = null;
    replies?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _worker = null;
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
  static int _nextCallId = 1;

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

  /// Queues [op] for the worker. A write is staged in [stagingRoot] (the
  /// system temp without one) and moved into place only on success; the
  /// answer names the destination paths.
  @override
  MediaCall call(String op, Map<String, Object?> args, {String? stagingRoot}) {
    final call = _NativeCall._(this, _nextCallId++, op, args, stagingRoot);
    _queue = _queue.then((_) => call._run());
    return call;
  }

  void _cancel(int callId) => _worker.cancel(callId);

  @override
  void close() {
    if (_closed) return;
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

/// One queued call, with its own cancellation: a queued call cancelled before
/// it starts never reaches the worker, and an in-flight cancel names only this
/// call's id.
class _NativeCall implements MediaCall {
  _NativeCall._(this._owner, this._id, this._op, this._args, this._stagingRoot);

  final NativeTools _owner;
  final int _id;
  final String _op;
  final Map<String, Object?> _args;
  final String? _stagingRoot;
  final Completer<MediaOutcome> _outcome = Completer<MediaOutcome>();
  bool _cancelled = false;
  bool _started = false;

  @override
  Future<MediaOutcome> get outcome => _outcome.future;

  @override
  void cancel() {
    if (_cancelled || _outcome.isCompleted) return;
    _cancelled = true;
    if (_started) {
      _owner._cancel(_id);
    } else {
      _complete(const MediaOutcome.failed(_stoppedError));
    }
  }

  Future<void> _run() async {
    if (_cancelled) return;
    if (_owner._closed) {
      _complete(const MediaOutcome.failed(_closedError));
      return;
    }
    _started = true;
    MediaStaging? staged;
    MediaOutcome outcome;
    try {
      staged = await MediaStaging.prepare(
        _op,
        _args,
        root: _stagingRoot,
        callId: _id,
      );
      if (_cancelled) {
        outcome = const MediaOutcome.failed(_stoppedError);
      } else if (_owner._closed) {
        outcome = const MediaOutcome.failed(_closedError);
      } else {
        final request = jsonEncode(_jsonSafe(staged?.stage(_args) ?? _args));
        final response = await _owner._worker.call(_id, _op, request);
        final answer = NativeTools.decode(response);
        outcome = answer.ok && staged != null
            ? MediaOutcome.ok(await staged.commit(answer.result))
            : answer;
      }
    } on MediaStageError catch (e) {
      outcome = MediaOutcome.failed(e.message);
    } catch (e) {
      outcome = MediaOutcome.failed("The media library failed: $e");
    }
    if (staged != null) await staged.cleanup();
    _complete(outcome);
  }

  void _complete(MediaOutcome outcome) {
    if (!_outcome.isCompleted) _outcome.complete(outcome);
  }
}

/// A request value with every string made well-formed, so [jsonEncode] cannot
/// emit the lone surrogate escapes yyjson refuses.
Object? _jsonSafe(Object? value) {
  if (value is String) return _wellFormed(value);
  if (value is Map) {
    final safe = <String, Object?>{};
    for (final MapEntry(:key, :value) in value.entries) {
      safe[_wellFormed("$key")] = _jsonSafe(value);
    }
    return safe;
  }
  if (value is List) return [for (final item in value) _jsonSafe(item)];
  return value;
}

/// Unpaired UTF-16 surrogates become U+FFFD, which is what the previous
/// parser did; Dart's jsonEncode writes them as escapes yyjson rejects.
String _wellFormed(String s) {
  final units = s.codeUnits;
  StringBuffer? out;
  var i = 0;
  while (i < units.length) {
    final unit = units[i];
    final paired =
        unit >= 0xD800 &&
        unit <= 0xDBFF &&
        i + 1 < units.length &&
        units[i + 1] >= 0xDC00 &&
        units[i + 1] <= 0xDFFF;
    if (paired) {
      if (out != null) {
        out.writeCharCode(unit);
        out.writeCharCode(units[i + 1]);
      }
      i += 2;
      continue;
    }
    if (unit >= 0xD800 && unit <= 0xDFFF) {
      (out ??= StringBuffer(s.substring(0, i))).writeCharCode(0xFFFD);
    } else if (out != null) {
      out.writeCharCode(unit);
    }
    i++;
  }
  return out?.toString() ?? s;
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
      final callId = request[0] as int;
      final op = request[1] as String;
      final args = request[2] as String;
      final reply = request[3] as SendPort;
      reply.send(invoke(call, free, callId, op, args));
    });
  } catch (_) {
    ready.send(null);
  }
}

/// One call through the shim, the response copied out before it is freed.
String invoke(
  CallDart call,
  FreeDart free,
  int callId,
  String op,
  String request,
) {
  final opPtr = op.toNativeUtf8();
  final requestPtr = request.toNativeUtf8();
  final out = calloc<Pointer<Utf8>>();
  try {
    call(callId, opPtr, requestPtr, out);
    final response = out.value;
    if (response == nullptr) {
      return _failedJson("The media library returned no response.");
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
