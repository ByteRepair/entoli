import "dart:convert";
import "dart:ffi";
import "dart:isolate";

import "package:ffi/ffi.dart";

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
