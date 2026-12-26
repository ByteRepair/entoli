import "dart:async";
import "dart:convert";
import "dart:io";

import "package:entoli_core/model/media_tools.dart";
import "package:entoli_media/entoli_media.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

/// A worker that answers nothing until the test hands it a response.
class _FakeWorker implements MediaWorker {
  final calls = <(int, String, String)>[];
  final _waiting = <Completer<String>>[];
  final cancels = <int>[];
  bool closed = false;

  @override
  Future<String> call(int callId, String op, String requestJson) {
    calls.add((callId, op, requestJson));
    final completer = Completer<String>();
    _waiting.add(completer);
    return completer.future;
  }

  void answer(int at, String response) => _waiting[at].complete(response);

  @override
  void cancel(int callId) => cancels.add(callId);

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
      final firstId = worker.calls.single.$1;
      expect(firstId, greaterThan(0));
      expect(worker.calls.single.$2, PdfOp.info.op);
      expect(jsonDecode(worker.calls.single.$3), {"path": "a.pdf"});

      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      expect((await first.outcome).result, {"pages": 1});

      await pumpEventQueue();
      expect(worker.calls, hasLength(2));
      expect(worker.calls[1].$1, isNot(firstId));
      expect(worker.calls[1].$2, PdfOp.render.op);
      worker.answer(1, '{"ok":true,"result":null}');
      expect((await second.outcome).ok, isTrue);
    });

    test("cancelling a call raises only that call's id", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(MediaOp.convert.op, {
        "path": "in.mp4",
        "output": "out.mp4",
      });
      final second = tools.call(PdfOp.info.op, {"path": "b.pdf"});
      await pumpEventQueue();
      final firstId = worker.calls[0].$1;

      first.cancel();
      expect(worker.cancels, [firstId]);
      worker.answer(0, '{"ok":false,"error":"Stopped."}');
      final outcome = await first.outcome;
      expect(outcome.ok, isFalse);
      expect(outcome.error, "Stopped.");

      first.cancel();
      expect(worker.cancels, [firstId]);

      await pumpEventQueue();
      final secondId = worker.calls[1].$1;
      expect(secondId, isNot(firstId));
      second.cancel();
      expect(worker.cancels, [firstId, secondId]);
    });

    test("a queued call cancelled before it starts never runs", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final second = tools.call(PdfOp.info.op, {"path": "b.pdf"});
      await pumpEventQueue();

      second.cancel();
      expect(worker.cancels, isEmpty);
      final stopped = await second.outcome;
      expect(stopped.ok, isFalse);
      expect(stopped.error, "Stopped.");
      worker.answer(0, '{"ok":true,"result":1}');
      expect((await first.outcome).result, 1);
      expect(worker.calls, hasLength(1));

      final third = tools.call(PdfOp.info.op, {"path": "c.pdf"});
      await pumpEventQueue();
      expect(worker.calls, hasLength(2));
      expect(worker.calls[1].$1, isNot(worker.calls[0].$1));
      worker.answer(1, '{"ok":true,"result":3}');
      expect((await third.outcome).result, 3);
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

  group("staging", () {
    String tempDir() {
      final dir = Directory.systemTemp.createTempSync("entoli-media-test");
      addTearDown(() => dir.deleteSync(recursive: true));
      return dir.path;
    }

    List<String> children(String dir) {
      final d = Directory(dir);
      if (!d.existsSync()) return const [];
      return [for (final e in d.listSync()) p.basename(e.path)];
    }

    Map<String, Object?> request(_FakeWorker worker, int at) =>
        (jsonDecode(worker.calls[at].$3) as Map).cast<String, Object?>();

    test(
      "a write is staged under the root and lands at its destination",
      () async {
        final dir = tempDir();
        final staging = p.join(dir, ".entoli-tmp");
        final input = p.join(dir, "in.mp4");
        File(input).writeAsStringSync("in");
        final destination = p.join(dir, "out.mp4");
        final worker = _FakeWorker();
        final tools = NativeTools.over(worker);
        final call = tools.call(MediaOp.convert.op, {
          "path": input,
          "output": destination,
        }, stagingRoot: staging);
        await pumpEventQueue();
        final staged = request(worker, 0)["output"] as String;
        expect(p.isWithin(staging, staged), isTrue);
        expect(p.basename(staged), "out.mp4");
        expect(File(destination).existsSync(), isFalse);
        File(staged).writeAsStringSync("converted");
        worker.answer(
          0,
          jsonEncode({
            "ok": true,
            "result": {"output": staged, "video_codec": "mpeg4"},
          }),
        );
        final outcome = await call.outcome;
        expect(outcome.ok, isTrue);
        final result = (outcome.result as Map).cast<String, Object?>();
        expect(result["output"], destination);
        expect(result["video_codec"], "mpeg4");
        expect(File(destination).readAsStringSync(), "converted");
        expect(children(staging), isEmpty);
      },
    );

    test(
      "a failed write keeps its destination and cleans its staging",
      () async {
        final dir = tempDir();
        final staging = p.join(dir, ".entoli-tmp");
        final destination = p.join(dir, "out.png");
        File(destination).writeAsBytesSync([9, 9, 9]);
        final worker = _FakeWorker();
        final tools = NativeTools.over(worker);
        final call = tools.call(ImageOp.convert.op, {
          "path": p.join(dir, "in.png"),
          "output": destination,
        }, stagingRoot: staging);
        await pumpEventQueue();
        final staged = request(worker, 0)["output"] as String;
        File(staged).writeAsStringSync("partial");
        worker.answer(0, '{"ok":false,"error":"boom"}');
        final outcome = await call.outcome;
        expect(outcome.ok, isFalse);
        expect(outcome.error, "boom");
        expect(File(destination).readAsBytesSync(), [9, 9, 9]);
        expect(children(staging), isEmpty);
      },
    );

    test("an in-place edit replaces its source only after success", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final source = p.join(dir, "in.png");
      File(source).writeAsBytesSync([1, 2, 3]);
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(ImageOp.rotate.op, {
        "path": source,
        "output": source,
        "degrees": 90,
      }, stagingRoot: staging);
      await pumpEventQueue();
      final staged = request(worker, 0)["output"] as String;
      expect(p.equals(staged, source), isFalse);
      expect(File(source).readAsBytesSync(), [1, 2, 3]);
      File(staged).writeAsBytesSync([4, 5, 6]);
      worker.answer(
        0,
        jsonEncode({
          "ok": true,
          "result": {"output": staged},
        }),
      );
      final outcome = await call.outcome;
      expect(outcome.ok, isTrue);
      expect((outcome.result as Map)["output"], source);
      expect(File(source).readAsBytesSync(), [4, 5, 6]);
      expect(children(staging), isEmpty);
    });

    test("an in-place failure leaves its source untouched", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final source = p.join(dir, "in.png");
      File(source).writeAsBytesSync([1, 2, 3]);
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(ImageOp.crop.op, {
        "path": source,
        "output": source,
        "width": 1,
        "height": 1,
      }, stagingRoot: staging);
      await pumpEventQueue();
      final staged = request(worker, 0)["output"] as String;
      File(staged).writeAsBytesSync([4, 5, 6]);
      worker.answer(0, '{"ok":false,"error":"boom"}');
      final outcome = await call.outcome;
      expect(outcome.ok, isFalse);
      expect(outcome.error, "boom");
      expect(File(source).readAsBytesSync(), [1, 2, 3]);
      expect(children(staging), isEmpty);
    });

    test(
      "a render stages out_dir and moves its pages into the destination",
      () async {
        final dir = tempDir();
        final staging = p.join(dir, ".entoli-tmp");
        final outDir = p.join(dir, "pages");
        final worker = _FakeWorker();
        final tools = NativeTools.over(worker);
        final call = tools.call(PdfOp.render.op, {
          "path": p.join(dir, "a.pdf"),
          "out_dir": outDir,
        }, stagingRoot: staging);
        await pumpEventQueue();
        final staged = request(worker, 0)["out_dir"] as String;
        expect(p.isWithin(staging, staged), isTrue);
        final page = p.join(staged, "page-1.png");
        File(page).writeAsBytesSync([1]);
        worker.answer(
          0,
          jsonEncode({
            "ok": true,
            "result": {
              "files": [page],
              "pages": 1,
            },
          }),
        );
        final outcome = await call.outcome;
        expect(outcome.ok, isTrue);
        final finalPage = p.join(outDir, "page-1.png");
        expect((outcome.result as Map)["files"], [finalPage]);
        expect(File(finalPage).readAsBytesSync(), [1]);
        expect(children(staging), isEmpty);
      },
    );

    test("duplicate rendered pages are moved once", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final outDir = p.join(dir, "pages");
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(PdfOp.render.op, {
        "path": p.join(dir, "a.pdf"),
        "out_dir": outDir,
      }, stagingRoot: staging);
      await pumpEventQueue();
      final staged = request(worker, 0)["out_dir"] as String;
      final page = p.join(staged, "page-1.png");
      File(page).writeAsBytesSync([1]);
      worker.answer(
        0,
        jsonEncode({
          "ok": true,
          "result": {
            "files": [page, page],
            "pages": 1,
          },
        }),
      );
      final outcome = await call.outcome;
      expect(outcome.ok, isTrue);
      expect((outcome.result as Map)["files"], [p.join(outDir, "page-1.png")]);
      expect(children(staging), isEmpty);
    });

    test("a render commit failure leaves the destination as it was", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final outDir = p.join(dir, "pages");
      Directory(outDir).createSync(recursive: true);
      final existing = p.join(outDir, "page-1.png");
      File(existing).writeAsBytesSync([1, 2, 3]);
      Directory(p.join(outDir, "page-2.png")).createSync(recursive: true);
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(PdfOp.render.op, {
        "path": p.join(dir, "a.pdf"),
        "out_dir": outDir,
      }, stagingRoot: staging);
      await pumpEventQueue();
      final staged = request(worker, 0)["out_dir"] as String;
      final p1 = p.join(staged, "page-1.png");
      final p2 = p.join(staged, "page-2.png");
      File(p1).writeAsBytesSync([4, 5, 6]);
      File(p2).writeAsBytesSync([7, 8, 9]);
      worker.answer(
        0,
        jsonEncode({
          "ok": true,
          "result": {
            "files": [p1, p2],
            "pages": 2,
          },
        }),
      );
      final outcome = await call.outcome;
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains("directory"));
      expect(File(existing).readAsBytesSync(), [1, 2, 3]);
      expect(Directory(p.join(outDir, "page-2.png")).existsSync(), isTrue);
      expect(children(staging), isEmpty);
    });

    test(
      "a cancelled write cleans its staging and leaves the destination",
      () async {
        final dir = tempDir();
        final staging = p.join(dir, ".entoli-tmp");
        final destination = p.join(dir, "out.mp4");
        final worker = _FakeWorker();
        final tools = NativeTools.over(worker);
        final call = tools.call(MediaOp.convert.op, {
          "path": p.join(dir, "in.mp4"),
          "output": destination,
        }, stagingRoot: staging);
        await pumpEventQueue();
        final id = worker.calls.single.$1;
        final staged = request(worker, 0)["output"] as String;
        File(staged).writeAsStringSync("partial");
        call.cancel();
        expect(worker.cancels, [id]);
        worker.answer(0, '{"ok":false,"error":"Stopped."}');
        final outcome = await call.outcome;
        expect(outcome.error, "Stopped.");
        expect(File(destination).existsSync(), isFalse);
        expect(children(staging), isEmpty);
      },
    );

    test("a queued write cancelled before it starts never stages", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final first = tools.call(PdfOp.info.op, {"path": "a.pdf"});
      final second = tools.call(MediaOp.convert.op, {
        "path": "in.mp4",
        "output": p.join(dir, "out.mp4"),
      }, stagingRoot: staging);
      await pumpEventQueue();
      second.cancel();
      expect((await second.outcome).error, "Stopped.");
      expect(children(staging), isEmpty);
      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      expect((await first.outcome).ok, isTrue);
      expect(worker.calls, hasLength(1));
    });

    test("a read is forwarded unchanged", () async {
      final dir = tempDir();
      final staging = p.join(dir, ".entoli-tmp");
      final path = p.join(dir, "a.pdf");
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(PdfOp.info.op, {
        "path": path,
      }, stagingRoot: staging);
      await pumpEventQueue();
      expect(request(worker, 0), {"path": path});
      expect(Directory(staging).existsSync(), isFalse);
      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      expect((await call.outcome).result, {"pages": 1});
    });

    test("a write without a staging root still stages", () async {
      final dir = tempDir();
      final input = p.join(dir, "in.mp4");
      File(input).writeAsStringSync("in");
      final destination = p.join(dir, "out.mp4");
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(MediaOp.convert.op, {
        "path": input,
        "output": destination,
      });
      await pumpEventQueue();
      final staged = request(worker, 0)["output"] as String;
      expect(p.equals(staged, destination), isFalse);
      File(staged).writeAsStringSync("converted");
      worker.answer(
        0,
        jsonEncode({
          "ok": true,
          "result": {"output": staged},
        }),
      );
      final outcome = await call.outcome;
      expect(outcome.ok, isTrue);
      expect((outcome.result as Map)["output"], destination);
      expect(File(destination).readAsStringSync(), "converted");
      expect(children(dir), unorderedEquals(["in.mp4", "out.mp4"]));
    });

    test(
      "a write without its output path is refused before the worker",
      () async {
        final worker = _FakeWorker();
        final tools = NativeTools.over(worker);
        final outcome = await tools.call(MediaOp.convert.op, {
          "path": "in.mp4",
        }).outcome;
        expect(outcome.ok, isFalse);
        expect(outcome.error, "A media write needs the output path.");
        expect(worker.calls, isEmpty);
      },
    );

    test("lone UTF-16 surrogates are made well-formed for the shim", () async {
      final worker = _FakeWorker();
      final tools = NativeTools.over(worker);
      final call = tools.call(PdfOp.info.op, {"path": "a\ud800b\ud83d\ude00c"});
      await pumpEventQueue();
      expect(request(worker, 0)["path"], "a\uFFFDb\u{1F600}c");
      worker.answer(0, '{"ok":true,"result":{"pages":1}}');
      await call.outcome;
    });
  });
}
