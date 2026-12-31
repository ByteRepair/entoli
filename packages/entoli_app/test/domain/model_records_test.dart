import "dart:convert";

import "package:file/file.dart";
import "package:file/memory.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/model_records.dart";

/// A model is its id and one field, enough to tell a record from a guess.
typedef _Model = ({String id, String kind});

class _Store with ModelRecords<_Model> {
  _Store(this.fileSystem, {this.known = const {}});

  @override
  final FileSystem fileSystem;

  /// What a directory with no record can be described as.
  final Map<String, String> known;

  @override
  Iterable<String> get recordRoots => ["/m/a", "/m/b"];

  @override
  String get logTag => "test";

  @override
  String idOf(_Model model) => model.id;

  @override
  Map<String, Object?> encode(_Model model) => {
    "id": model.id,
    "kind": model.kind,
  };

  @override
  _Model? decode(Object? json, String directory) => switch (json) {
    {"id": final String id, "kind": final String kind} => (id: id, kind: kind),
    _ => null,
  };

  @override
  _Model? describeUnrecorded(String id, String directory) =>
      known[id] == null ? null : (id: id, kind: known[id]!);

  @override
  bool holdsAll(_Model model, String directory) =>
      model.kind != "needs-file" ||
      fileSystem.file("$directory/weights").existsSync();
}

void main() {
  late MemoryFileSystem fs;
  late List<String> logged;
  late DebugPrintCallback saved;

  setUp(() {
    fs = MemoryFileSystem();
    logged = [];
    saved = debugPrint;
    debugPrint = (message, {wrapWidth}) => logged.add(message ?? "");
  });
  tearDown(() => debugPrint = saved);

  void dir(String path, {Object? record, bool whole = true}) {
    fs.directory(path).createSync(recursive: true);
    if (whole) fs.file("$path/${ModelRecords.marker}").writeAsStringSync("");
    if (record != null) {
      fs
          .file("$path/${ModelRecords.record}")
          .writeAsStringSync(record is String ? record : jsonEncode(record));
    }
  }

  test("lists every recorded, whole directory under each root", () {
    dir("/m/a/two", record: {"id": "two", "kind": "x"});
    dir("/m/a/one", record: {"id": "one", "kind": "x"});
    dir("/m/b/three", record: {"id": "three", "kind": "y"});
    dir("/m/a/half", record: {"id": "half", "kind": "x"}, whole: false);

    expect(_Store(fs).downloadedSync().map((m) => m.id), [
      "one",
      "two",
      "three",
    ]);
  });

  test("a directory from before records is described and recorded", () {
    dir("/m/a/old");
    final store = _Store(fs, known: {"old": "legacy"});

    expect(store.downloadedOfSync("old"), (id: "old", kind: "legacy"));
    expect(
      jsonDecode(fs.file("/m/a/old/${ModelRecords.record}").readAsStringSync()),
      {"id": "old", "kind": "legacy"},
    );
    // The record now answers, with nothing left to describe it from.
    expect(_Store(fs).downloadedOfSync("old")?.kind, "legacy");
  });

  test("a record that will not read is skipped and logged, not the list", () {
    dir("/m/a/good", record: {"id": "good", "kind": "x"});
    dir("/m/a/broken", record: "{not json");
    dir("/m/a/vague", record: {"id": "vague"});
    dir("/m/a/unknown");

    expect(_Store(fs).downloadedSync().map((m) => m.id), ["good"]);
    expect(logged, hasLength(3));
    expect(logged, everyElement(startsWith("[test] ")));
    expect(logged.join("\n"), allOf(contains("broken"), contains("vague")));
    expect(logged.join("\n"), contains("unknown"));
  });

  test("a record missing a file its model needs is not installed", () {
    dir("/m/a/m", record: {"id": "m", "kind": "needs-file"});
    expect(_Store(fs).downloadedSync(), isEmpty);
    fs.file("/m/a/m/weights").writeAsStringSync("");
    expect(_Store(fs).downloadedSync(), hasLength(1));
  });

  test(
    "the list is cached; recording, forgetting and rescans move it",
    () async {
      final store = _Store(fs);
      expect(store.downloadedSync(), isEmpty);
      dir("/m/a/later", record: {"id": "later", "kind": "x"});
      expect(store.downloadedSync(), isEmpty);
      expect(store.rescan(), {"later"});

      fs.directory("/m/b/new").createSync(recursive: true);
      await store.recordInstalled((id: "new", kind: "y"), "/m/b/new");
      expect(fs.file("/m/b/new/${ModelRecords.marker}").existsSync(), isTrue);
      expect(store.downloadedSync().map((m) => m.id), {"later", "new"});

      store.forget("later");
      expect(store.downloadedSync().map((m) => m.id), ["new"]);
    },
  );
}
