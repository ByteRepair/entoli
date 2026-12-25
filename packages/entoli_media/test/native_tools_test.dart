import "dart:async";
import "dart:convert";

import "package:entoli_core/model/media_tools.dart";
import "package:entoli_media/src/native_tools.dart";
import "package:flutter_test/flutter_test.dart";

/// A worker that answers nothing until the test hands it a response.
class _FakeWorker implements MediaWorker {
  final calls = <(String, String)>[];
  final _waiting = <Completer<String>>[];
  int cancels = 0;
  bool closed = false;

  @override
  Future<String> call(String op, String requestJson) {
    calls.add((op, requestJson));
    final completer = Completer<String>();
    _waiting.add(completer);
    return completer.future;
  }

  void answer(int at, String response) => _waiting[at].complete(response);

  @override
  void cancel() => cancels++;

  @override
  void close() => closed = true;
}

void main() {
  group("decode", () {
    test("keeps the result and the shim's error", () {
      final ok = NativeTools.decode('{"ok":true,"result":{"pages":3}}');
      expect(ok.ok, isTrue);
      expect(ok.result, {"pages": 3});

      final error = NativeTools.decode('{"ok":false,"error":"cannot open"}');
      expect(error.ok, isFalse);
      expect(error.error, "cannot open");

      final blank = NativeTools.decode('{"ok":false}');
      expect(blank.ok, isFalse);
      expect(blank.error, "The media library failed.");
    });

    test("no JSON, or not an object, is refused", () {
      for (final response in ["not json", "[1,2]", "3", "null"]) {
        final outcome = NativeTools.decode(response);
        expect(outcome.ok, isFalse, reason: response);
        expect(
          outcome.error,
          "The media library answered no JSON.",
          reason: response,
        );
      }
    });
  });

  group("the worker", () {
    test("calls run one at a time, in the order they were made", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final second = tools.call(PdfOp.render.op, {
        "path": "a.pdf",
        "out_dir": "out",
      });

      await pumpEventQueue();
      expect(worker.calls, hasLength(1));
      expect(worker.calls.single.$1, PdfOp.info.op);
      expect(jsonDecode(worker.calls.single.$2), {"path": "a.pdf"});

      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      expect((await first).result, {"pages": 1});

      await pumpEventQueue();
      expect(worker.calls, hasLength(2));
      expect(worker.calls[1].$1, PdfOp.render.op);
      worker.answer(1, '{"ok":true,"result":null}');
      expect((await second).ok, isTrue);
    });

    test("cancel raises the native flag and a stopped answer fails", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(MediaOp.convert.op, {
        "path": "in.mp4",
        "output": "out.mp4",
      });
      await pumpEventQueue();

      tools.cancel();
      expect(worker.cancels, 1);
      worker.answer(0, '{"ok":false,"error":"Stopped."}');
      final outcome = await call;
      expect(outcome.ok, isFalse);
      expect(outcome.error, "Stopped.");

      tools.cancel();
      expect(worker.cancels, 2);
    });

    test("a queued call still runs after a cancel", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final second = tools.call(PdfOp.info.op, {"path": "b.pdf"});
      await pumpEventQueue();

      tools.cancel();
      expect(worker.cancels, 1);
      worker.answer(0, '{"ok":false,"error":"Stopped."}');
      expect((await first).error, "Stopped.");

      await pumpEventQueue();
      expect(worker.calls, hasLength(2));
      expect(worker.calls[1].$1, PdfOp.info.op);
      worker.answer(1, '{"ok":true,"result":2}');
      expect((await second).result, 2);
    });

    test("a closed tool fails new calls and closes its worker", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      tools.close();
      expect(worker.closed, isTrue);

      final outcome = await tools.call(PdfOp.info.op, {"path": "a.pdf"});
      expect(outcome.ok, isFalse);
      expect(outcome.error, "The media library is closed.");
      expect(worker.calls, isEmpty);
    });
  });
}
