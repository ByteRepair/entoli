import "dart:async";
import "dart:convert";

import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/documents.dart";

/// A writer whose writes are [write] of the text, with no filesystem.
RenameWriter _writer(Future<void> Function(String path, String text) write) =>
    RenameWriter.over((path, bytes) => write(path, utf8.decode(bytes)));

void main() {
  test("overlapping writes run one at a time, in the order asked", () async {
    // The first write holds until released, so the other two arrive while it
    // runs.
    final hold = Completer<void>();
    final started = <String>[];
    final writer = _writer((path, text) async {
      started.add(text);
      if (text == "first") await hold.future;
    });

    final all = Future.wait([
      writer.write("settings", "first"),
      writer.write("settings", "second"),
      writer.write("settings", "third"),
    ]);
    await pumpEventQueue();
    expect(started, ["first"], reason: "the rest wait behind the first");

    hold.complete();
    await all;
    expect(started, ["first", "second", "third"]);
  });

  test("a failed write drains its entry and does not wedge the path", () async {
    var fail = true;
    final written = <String>[];
    final writer = _writer((path, text) async {
      if (fail) throw StateError("disk gone");
      written.add(text);
    });

    await expectLater(writer.write("settings", "lost"), throwsStateError);
    fail = false;
    await writer.write("settings", "kept");

    // The failure did not leave the queue stuck on the lost entry.
    expect(written, ["kept"]);
  });

  test(
    "a failed write is not an unhandled error beside the awaited one",
    () async {
      // The queue entry carries a caught error, so the await is the only copy
      // of the failure.
      final writer = _writer((path, text) async => throw StateError("no"));
      await expectLater(writer.write("settings", "text"), throwsStateError);
    },
  );

  test("different paths do not block each other", () async {
    final hold = Completer<void>();
    final started = <String>[];
    final writer = _writer((path, text) async {
      started.add(path);
      await hold.future;
    });

    final both = Future.wait([
      writer.write("settings", "a"),
      writer.write("other", "b"),
    ]);
    await pumpEventQueue();

    expect(started, ["settings", "other"]);
    hold.complete();
    await both;
  });

  test("paths drain once their tail finishes", () async {
    // The third write hangs on the hold, so `started` proves the drained path
    // ran it at once.
    final hang = Completer<void>();
    var calls = 0;
    var started = false;
    final writer = _writer((path, text) async {
      calls += 1;
      if (calls == 3) {
        started = true;
        await hang.future;
      }
    });

    await writer.write("settings", "a");
    await writer.write("settings", "b");

    // The entry leaves one microtask behind the write's completion, so let it
    // land.
    await pumpEventQueue();
    expect(writer.pendingWrites, 0);

    // A third write now starts at once rather than behind an answered tail.
    final third = writer.write("settings", "c");
    await pumpEventQueue();
    expect(started, isTrue, reason: "the drained path starts its next write");
    expect(writer.pendingWrites, 1);

    hang.complete();
    await third;
    await pumpEventQueue();
    expect(writer.pendingWrites, 0);
  });

  group("Documents keeps the newest text when a write fails", () {
    const path = "/chats/c1/meta.json";

    /// The documents over a file holding "old", read so the old text is the
    /// one cached, with every write going through [write].
    Documents docsWith(Future<void> Function(String, String) write) {
      final fs = MemoryFileSystem();
      fs.directory("/chats/c1").createSync(recursive: true);
      fs.file(path).writeAsStringSync("old");
      final docs = Documents.over(fs, _writer(write));
      expect(docs.read(path), "old");
      return docs;
    }

    test("with nothing queued behind it", () async {
      final docs = docsWith((path, text) async => throw StateError("no disk"));
      await expectLater(docs.write(path, "new"), throwsStateError);
      expect(docs.read(path), "old");
    });

    test("behind a newer write", () async {
      final hold = Completer<void>();
      var calls = 0;
      final docs = docsWith((path, text) async {
        if (++calls == 1) {
          await hold.future;
          throw StateError("no disk");
        }
      });

      final failed = docs.write(path, "first");
      final kept = docs.write(path, "second");
      hold.complete();
      await expectLater(failed, throwsStateError);
      await kept;
      expect(docs.read(path), "second");
    });

    test("for a path forgotten while it was written", () async {
      final hold = Completer<void>();
      final fs = MemoryFileSystem();
      fs.directory("/chats/c1").createSync(recursive: true);
      fs.file(path).writeAsStringSync("old");
      final docs = Documents.over(
        fs,
        _writer((path, text) async {
          await hold.future;
          throw StateError("no disk");
        }),
      );
      expect(docs.read(path), "old");

      final failed = docs.write(path, "new");
      await pumpEventQueue();
      fs.file(path).deleteSync();
      docs.forget(path);
      hold.complete();

      await expectLater(failed, throwsStateError);
      expect(docs.read(path), isNull);
    });
  });
}
