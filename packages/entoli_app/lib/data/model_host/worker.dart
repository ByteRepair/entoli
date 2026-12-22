import "dart:async";
import "dart:isolate";

import "package:entoli_core/model/model_process.dart";

class IsolateWorker implements Worker {
  IsolateWorker._(this._to, this._out);

  final SendPort _to;
  final StreamController<Object?> _out;

  /// Buffered rather than handed the port directly: a `ReceivePort` can only
  /// be listened to once, and the first thing through it is the worker's own
  /// send port.
  @override
  Stream<Object?> get messages => _out.stream;

  static Future<IsolateWorker> spawn(
    WorkerKind kind,
    List<Object?> argument,
  ) async {
    final port = ReceivePort();
    final out = StreamController<Object?>();
    final ready = Completer<SendPort>();
    port.listen((message) {
      if (message is SendPort && !ready.isCompleted) {
        return ready.complete(message);
      }
      // The worker's last word, once it has freed its models: closing here
      // keeps this side listening long enough to know the native handles have
      // gone.
      if (message case ["closed"]) return port.close();
      out.add(message);
    });
    await Isolate.spawn(kind.entry, (port.sendPort, argument));
    return IsolateWorker._(await ready.future, out);
  }

  @override
  void send(Object? message) => _to.send(message);

  /// The close message and nothing else: `Isolate.kill` is a control message
  /// that pre-empts anything queued, so the worker would never reach the arm
  /// that frees its recognizer, its detector or its voice — native handles,
  /// released only by ending the loop.
  @override
  void close() {
    _to.send(["close"]);
    unawaited(_out.close());
  }
}
