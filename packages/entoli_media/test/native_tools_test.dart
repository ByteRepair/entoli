import "dart:async";
import "dart:convert";

import "package:entoli_core/model/media_tools.dart";
import "package:entoli_media/entoli_media.dart";
import "package:flutter_test/flutter_test.dart";

/// A worker that answers nothing until the test hands it a response.
class _FakeWorker implements MediaWorker {
  final calls = <(String, String)>[];
  final _waiting = <Completer<String>>[];
  int cancels = 0;
  int resets = 0;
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
  void reset() => resets++;

  @override
  void close() => closed = true;
}

void main() {
  group("decode", () {
    test("ok keeps the result", () {
      final outcome = NativeTools.decode('{"ok":true,"result":{"pages":3}}');
      expect(outcome.ok, isTrue);
      expect(outcome.result, {"pages": 3});
    });

    test("an error keeps the shim's message", () {
      final outcome = NativeTools.decode('{"ok":false,"error":"cannot open"}');
      expect(outcome.ok, isFalse);
      expect(outcome.stopped, isFalse);
      expect(outcome.error, "cannot open");
    });

    test("an error without a message says the library failed", () {
      final outcome = NativeTools.decode('{"ok":false}');
      expect(outcome.ok, isFalse);
      expect(outcome.error, "The media library failed.");
    });

    test("cancelled is a stop", () {
      final outcome = NativeTools.decode('{"cancelled":true}');
      expect(outcome.ok, isFalse);
      expect(outcome.stopped, isTrue);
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
      final firstOutcome = first.outcome;
      final secondOutcome = second.outcome;

      await pumpEventQueue();
      expect(worker.calls, hasLength(1));
      expect(worker.calls.single.$1, PdfOp.info.op);
      expect(jsonDecode(worker.calls.single.$2), {"path": "a.pdf"});
      expect(worker.resets, 1);

      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      expect((await firstOutcome).result, {"pages": 1});

      await pumpEventQueue();
      expect(worker.calls, hasLength(2));
      expect(worker.calls[1].$1, PdfOp.render.op);
      expect(worker.resets, 2);

      worker.answer(1, '{"ok":true,"result":null}');
      expect((await secondOutcome).ok, isTrue);
    });

    test("cancelling the call in flight raises the native flag", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(MediaOp.convert.op, {
        "path": "in.mp4",
        "output": "out.mp4",
      });
      final outcome = call.outcome;
      await pumpEventQueue();

      call.cancel();
      expect(worker.cancels, 1);
      worker.answer(0, '{"cancelled":true}');
      final result = await outcome;
      expect(result.stopped, isTrue);
      expect(result.ok, isFalse);
    });

    test("a call cancelled while queued never reaches the worker", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final second = tools.call(PdfOp.info.op, {"path": "b.pdf"});
      final firstOutcome = first.outcome;
      final secondOutcome = second.outcome;

      second.cancel();
      await pumpEventQueue();
      expect(worker.calls, hasLength(1));
      expect(worker.cancels, 0);

      worker.answer(0, '{"ok":true,"result":1}');
      expect((await firstOutcome).ok, isTrue);
      final stopped = await secondOutcome;
      expect(stopped.stopped, isTrue);
      expect(worker.calls, hasLength(1));
    });

    test("cancelling a finished call raises no flag", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final outcome = call.outcome;
      await pumpEventQueue();
      worker.answer(0, '{"ok":true,"result":1}');
      await outcome;

      call.cancel();
      expect(worker.cancels, 0);
    });

    test("a closed tool fails new calls and closes its worker", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      tools.close();
      expect(worker.closed, isTrue);

      final outcome = await tools.call(PdfOp.info.op, {
        "path": "a.pdf",
      }).outcome;
      expect(outcome.ok, isFalse);
      expect(outcome.error, "The media library is closed.");
      expect(worker.calls, isEmpty);
    });
  });
}
