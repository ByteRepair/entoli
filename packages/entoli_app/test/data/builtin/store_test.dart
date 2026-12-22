import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/memory/store.dart";

/// Runs [body] on a clock a second further on at every reading, so memories
/// added one after another are dated one after another — "newest first" is
/// then decided by the store, not by whether two writes landed inside the
/// same tick of the machine's clock.
Future<T> ticking<T>(Future<T> Function() body) {
  var now = DateTime.utc(2026);
  return withClock(
    Clock(() => now = now.add(const Duration(seconds: 1))),
    body,
  );
}

void main() {
  late Directory tmp;
  late String dir;
  late MemoryStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("memory_store_test_");
    dir = p.join(tmp.path, "memory");
    store = MemoryStore(const LocalFileSystem(), dir);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test("add writes a memory and entries reads it back", () async {
    final entry = await store.add("the user prefers tabs", chat: "chat-1");

    final entries = await store.entries();
    expect(entries, hasLength(1));
    expect(entries.single.id, entry.id);
    expect(entries.single.text, "the user prefers tabs");
    expect(entries.single.chat, "chat-1");
  });

  test("add trims the text and refuses an empty one", () async {
    final entry = await store.add("  padded  ");
    expect(entry.text, "padded");
    expect(() => store.add("   "), throwsArgumentError);
  });

  test("a torn last line ends the replay, the whole lines stand", () async {
    await store.add("a whole memory");
    File(
      p.join(dir, "memories.jsonl"),
    ).writeAsStringSync('{"t":"m","id":"torn",', mode: FileMode.append);

    final entries = await store.entries();
    expect(entries, hasLength(1));
    expect(entries.single.text, "a whole memory");
  });

  test("a log written behind the store's back is picked up", () async {
    await store.add("flutter is here");
    File(p.join(dir, "memories.jsonl")).writeAsStringSync(
      "${jsonEncode({"t": "m", "id": "side", "text": "kotlin was written to the log directly", "at": "2026-01-01T00:00:00.000Z"})}\n",
      mode: FileMode.append,
    );

    expect((await store.entries()), hasLength(2));
    expect((await store.search("kotlin")), hasLength(1));
  });

  group("search", () {
    test("a word two memories share finds both", () async {
      await store.add("the user writes Kotlin");
      await store.add("the tests are in Kotlin");
      await store.add("invoices go out on Friday");

      expect(await store.search("kotlin"), hasLength(2));
    });

    test("two matching words beat one, equals come newest first, and the "
        "cap is five", () async {
      await ticking(() async {
        await store.add("word0 and word1 appear together");
        for (var i = 0; i < 7; i++) {
          await store.add("word$i only appears here");
        }
      });

      final hits = await store.search("word0 word1 word2 word3 word4 word5");

      expect(hits.map((e) => e.text.split(" ").first), [
        "word0",
        "word5",
        "word4",
        "word3",
        "word2",
      ]);
      expect(hits.first.text, contains("together"));
    });
  });

  group("recall", () {
    Future<List<String>> recalled(String prompt) async => [
      for (final entry in MemoryStore.recall(prompt, await store.entries()))
        entry.text,
    ];

    test("a word every memory carries recalls nothing", () async {
      await store.add("the first note");
      await store.add("the second note");
      await store.add("the third note");

      expect(await recalled("read the note"), isEmpty);
    });

    test("the one memory a prompt names comes before those sharing many "
        "everyday words with it", () async {
      const everyday = "we should look at how this works and then";
      await store.add("Athena ships on Friday");
      for (var i = 0; i < 10; i++) {
        await store.add("$everyday stop$i");
      }
      for (var i = 0; i < 30; i++) {
        await store.add("unrelated$i");
      }

      final found = await recalled("$everyday tell Athena");
      expect(found, hasLength(recallLimit));
      expect(found.first, "Athena ships on Friday");
    });

    test("a word only one memory holds recalls it, whatever its "
        "ending", () async {
      await store.add("invoices go out on Friday");
      await store.add("the user writes Kotlin");

      expect(await recalled("draft an invoice for a client"), [
        "invoices go out on Friday",
      ]);
    });
  });

  group("update", () {
    test("the old position in the list stands, the text moves", () async {
      final first = await store.add("first");
      await store.add("second");
      await store.update(first.id, "first, revised");

      final entries = await store.entries();
      expect([for (final e in entries) e.text], ["first, revised", "second"]);
    });

    test("an update to a missing or deleted id writes nothing", () async {
      final gone = await store.add("a fact");
      await store.delete(gone.id);

      expect(
        await store.update("no-such-id", "a fact with no predecessor"),
        isNull,
      );
      expect(await store.update(gone.id, "a fact revived"), isNull);
      expect(await store.entries(), isEmpty);
      await store.add("a later fact");
      expect([for (final e in await store.entries()) e.text], ["a later fact"]);
    });

    test("an empty update is refused", () async {
      final entry = await store.add("a memory");
      expect(() => store.update(entry.id, "  "), throwsArgumentError);
      expect(await store.entries(), hasLength(1));
    });
  });

  group("pinning", () {
    test("the last pin or unpin stands", () async {
      final entry = await store.add("toggle me");
      await store.pin(entry.id);
      await store.unpin(entry.id);
      await store.pin(entry.id);
      expect((await store.entries()).single.pinned, isTrue);
    });

    test("a pin for a memory that is not there changes nothing", () async {
      await store.pin("no-such-id");
      await store.add("a memory");
      expect(await store.entries(), hasLength(1));
      expect((await store.entries()).single.pinned, isFalse);
    });

    test("a pin does not keep a tombstoned memory alive", () async {
      final entry = await store.add("doomed");
      await store.pin(entry.id);
      await store.delete(entry.id);
      expect(await store.entries(), isEmpty);
    });
  });

  group("maintain", () {
    test("drops, replacements and new ones all land", () async {
      final keep = await store.add("keep this");
      final drop = await store.add("drop this");
      final result = await store.maintain(
        delete: [drop.id, "no-such-id"],
        replaces: {keep.id: "keep this, revised"},
        add: ["a brand new fact"],
        chat: "chat-9",
      );

      expect(result, (added: 1, updated: 1, deleted: 1));
      final entries = await store.entries();
      expect(entries, hasLength(2));
      expect(
        entries.singleWhere((e) => e.id == keep.id).text,
        "keep this, revised",
      );
      expect(entries.singleWhere((e) => e.id == keep.id).chat, "chat-9");
      expect(entries.any((e) => e.text == "a brand new fact"), isTrue);
      // And the search index follows what the batch landed: the added memory
      // is recallable, the revised one by its new text.
      expect((await store.search("brand")).map((e) => e.text), [
        "a brand new fact",
      ]);
    });

    test("a replacement of a missing id lands as a new memory", () async {
      final result = await store.maintain(
        replaces: {"no-such-id": "fresh fact"},
      );
      expect(result, (added: 1, updated: 0, deleted: 0));
      final entries = await store.entries();
      expect(entries, hasLength(1));
      expect(entries.single.text, "fresh fact");
      expect(entries.single.id, isNot("no-such-id"));
    });

    test("a batch that answers with the store lands as nothing", () async {
      // The shape a model shown the store sends back: each kept memory
      // spent, rewritten to the text it already has, and added again.
      final first = await store.add("The user prefers concise answers.");
      final second = await store.add("the user works on formal verification");
      final result = await store.maintain(
        delete: [first.id, second.id],
        replaces: {first.id: first.text, second.id: second.text},
        add: [
          "the user prefers concise answers",
          "The user works on formal verification.",
          "The user works on  formal verification",
        ],
      );

      expect(result, (added: 0, updated: 0, deleted: 0));
      final entries = await store.entries();
      expect(entries.map((e) => e.id).toSet(), {first.id, second.id});
      expect(entries.map((e) => e.text).toSet(), {first.text, second.text});
    });

    test(
      "a replacement of an id the batch spends does not bring it back",
      () async {
        final stale = await store.add("the branch is feat/usage");
        final result = await store.maintain(
          delete: [stale.id],
          replaces: {stale.id: "the branch is feat/usage, now merged"},
        );

        expect(result, (added: 0, updated: 0, deleted: 1));
        expect(await store.entries(), isEmpty);
      },
    );

    test("a fact added twice in one batch is kept once", () async {
      final result = await store.maintain(
        add: ["The user is in Manchester.", "the user is in manchester"],
        replaces: {"no-such-id": "The user is in Manchester"},
      );

      expect(result, (added: 1, updated: 0, deleted: 0));
      // The replacement is read first, so its wording is the one kept.
      expect((await store.entries()).single.text, "The user is in Manchester");
    });

    test(
      "empty texts are skipped and an empty batch changes nothing",
      () async {
        await store.add("a memory");
        final result = await store.maintain(
          delete: [],
          replaces: {"no-such-id": "   "},
          add: ["", "  "],
        );
        expect(result, (added: 0, updated: 0, deleted: 0));
        expect(await store.entries(), hasLength(1));
      },
    );
  });

  group("renderIndex", () {
    test("one line per memory, newest first", () async {
      await store.add("the older note");
      await store.add("the newer note");
      final block = renderIndex(await store.entries());
      expect(block, "- the newer note\n- the older note");
    });

    test("a long line is cut and the block has a ceiling", () {
      final long = List.filled(20, "a memory long enough to matter").join(" ");
      final entries = [
        for (var i = 0; i < 20; i++)
          MemoryEntry(id: "id$i", text: long, at: DateTime(2026)),
      ];
      final block = renderIndex(entries);
      expect(block, contains("..."));
      expect(block.length, lessThan(indexBlockChars + indexEntryChars + 10));
    });
  });

  group("renderRecall", () {
    test("one line per memory", () async {
      await store.add("first memory");
      await store.add("second memory");
      final block = renderRecall(await store.entries());
      expect(block, contains("- first memory"));
      expect(block, contains("- second memory"));
      expect(block, isNot(contains("\n\n")));
    });

    test("a long memory is cut, and the block has a ceiling", () {
      final long = List.filled(20, "a memory long enough to matter").join(" ");
      expect(long.length, greaterThan(recallEntryChars));
      final entries = [
        for (var i = 0; i < 20; i++)
          MemoryEntry(id: "id$i", text: long, at: DateTime(2026)),
      ];
      final block = renderRecall(entries);
      expect(block, contains("..."));
      // The ceiling plus at most the one entry that tipped it over.
      expect(block.length, lessThan(recallBlockChars + recallEntryChars + 10));
    });
  });

  group("renderPinned", () {
    test("the pinned memories in full, newest first, the rest out", () async {
      await ticking(() async {
        final older = await store.add("an older pinned memory");
        await store.pin(older.id);
        await store.add("a plain memory");
        final newer = await store.add("a newer pinned memory");
        await store.pin(newer.id);
      });

      final block = renderPinned(await store.entries());
      expect(block, "- a newer pinned memory\n- an older pinned memory");
    });

    test("cut at the limit, the newest are the ones that fit", () {
      final entries = [
        for (var i = 0; i < pinnedLimit + 2; i++)
          MemoryEntry(
            id: "id$i",
            text: "memory $i",
            at: DateTime(2026, 1, 1, i),
            pinned: true,
          ),
      ];
      final block = renderPinned(entries);
      expect(block.split("\n"), hasLength(pinnedLimit));
      expect(block, isNot(contains("memory 0")));
      expect(block, isNot(contains("memory 1")));
      expect(block, contains("memory ${pinnedLimit + 1}"));
    });
  });

  group("consolidation", () {
    test(
      "the stamp is nothing until it is written, then the time it was given",
      () async {
        expect(await store.lastConsolidated(), isNull);
        final then = DateTime.utc(2026, 1, 2, 3);
        await store.stampConsolidated(then);
        expect(await store.lastConsolidated(), then);
      },
    );

    test("a stamp that will not parse reads as never", () async {
      final directory = Directory(dir);
      directory.createSync(recursive: true);
      File(p.join(dir, "consolidated")).writeAsStringSync("torn");
      expect(await store.lastConsolidated(), isNull);
    });

    test("the pass is shown every entry in full, newest first", () async {
      final first = await store.add("an older memory");
      final newer = await store.add("a newer memory");
      final block = renderConsolidation(await store.entries());
      expect(
        block,
        "- [${newer.id}] a newer memory\n- [${first.id}] an older memory",
      );
    });

    test("a grown store is cut at the ceiling, the oldest out", () {
      final n = consolidationMaxEntries + 10;
      final entries = [
        for (var i = 0; i < n; i++)
          MemoryEntry(id: "id$i", text: "memory $i", at: DateTime(2026)),
      ];
      final block = renderConsolidation(entries);
      expect(
        block,
        isNot(contains("- [id${n - consolidationMaxEntries - 1}]")),
      );
      expect(block, contains("- [id${n - consolidationMaxEntries}]"));
      expect(block.split("\n"), hasLength(consolidationMaxEntries));
    });
  });
}
