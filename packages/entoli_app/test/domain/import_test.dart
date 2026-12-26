import "dart:convert";

import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/import/conversation_importer.dart";
import "package:entoli_core/model/import/import_data.dart";
import "package:entoli_core/model/import/import_ledger.dart";
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/import/import_words.dart" show slugOf;
import "package:entoli_core/model/import/prompt_importer.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/store/import/import_ledger_store.dart";

void main() {
  group("the ledger", () {
    test("records and reads back per tool and id", () {
      final ledger = const ImportLedger()
          .record(ImportTool.claude, "s1", chat: "c1")
          .record(ImportTool.codex, "s1");
      expect(ledger.has(ImportTool.claude, "s1"), isTrue);
      expect(ledger.has(ImportTool.codex, "s1"), isTrue);
      expect(ledger.has(ImportTool.claude, "s2"), isFalse);

      final again = ImportLedger.fromJson(ledger.toJson());
      expect(again.has(ImportTool.claude, "s1"), isTrue);
      expect(
        again.entries[ImportLedger.keyOf(ImportTool.claude, "s1")]!.chat,
        "c1",
      );
    });

    test("records the project a folder was imported into", () {
      final ledger = const ImportLedger().recordProject("/work/a", "A");
      expect(ledger.projectAt("/work/a"), "A");
      final again = ImportLedger.fromJson(ledger.toJson());
      expect(again.projectAt("/work/a"), "A");
      expect(again.has(ImportTool.claude, "s1"), isFalse);
    });

    test("a value that is not an entry is dropped, not a crash", () {
      final ledger = ImportLedger.fromJson({
        "claude:ok": {"at": "2026-01-01T00:00:00.000Z"},
        "claude:bad": "nope",
      });
      expect(ledger.has(ImportTool.claude, "ok"), isTrue);
      expect(ledger.has(ImportTool.claude, "bad"), isFalse);
    });

    test("the store writes imports.json and reads it back", () async {
      final fs = MemoryFileSystem();
      final config = AppConfig.forDirectory(fs, "/data");
      final store = ImportLedgerStore(config);
      await store.load();
      expect(store.has(ImportTool.claude, "s1"), isFalse);

      await store.record(ImportTool.claude, "s1", chat: "chat-1");
      expect(fs.file(config.importsFile).existsSync(), isTrue);

      final reopened = ImportLedgerStore(config);
      await reopened.load();
      expect(reopened.has(ImportTool.claude, "s1"), isTrue);
    });

    test("imports.json is machine-local, so backups leave it out", () {
      final config = AppConfig.forDirectory(MemoryFileSystem(), "/data");
      expect(config.machineLocalFiles, contains(config.importsFile));
      expect(
        config.machineLocalFiles,
        contains("${config.importsFile}.corrupt"),
      );
    });

    test("a corrupt ledger is kept aside and a fresh one is written", () async {
      final fs = MemoryFileSystem();
      final config = AppConfig.forDirectory(fs, "/data");
      fs.file(config.importsFile)
        ..createSync(recursive: true)
        ..writeAsStringSync("null");
      final store = ImportLedgerStore(config);
      await store.load();
      expect(fs.file("${config.importsFile}.corrupt").existsSync(), isTrue);
      await store.record(ImportTool.claude, "s1");
      expect(store.has(ImportTool.claude, "s1"), isTrue);
      expect(
        fs.file(config.importsFile).readAsStringSync(),
        contains("claude:s1"),
      );
    });
  });

  group("an imported timestamp", () {
    test("reads seconds, milliseconds and microseconds", () {
      final moment = DateTime.utc(2023, 11, 14, 22, 13, 20);
      final ms = moment.millisecondsSinceEpoch;
      expect(importInstant(ms ~/ 1000)?.toUtc(), moment);
      expect(importInstant(ms)?.toUtc(), moment);
      expect(importInstant(ms * 1000)?.toUtc(), moment);
    });

    test("a non-finite number is null, not a throw", () {
      expect(importInstant(double.infinity), isNull);
    });
  });

  group("a conversation", () {
    final importer = ConversationImporter(
      ledger: const _NoLedger(),
      targets: _NoTargets(),
    );

    ImportedConversation conversation(List<ImportedMessage> messages) =>
        ImportedConversation(
          sourceId: "s1",
          title: "Chat",
          messages: messages,
          createdAt: DateTime.utc(2026, 1, 1),
        );

    test("is user and assistant text only, closing every turn", () {
      final records = importer.recordsOf(
        conversation(const [
          ImportedMessage(fromUser: true, text: "Hi"),
          ImportedMessage(fromUser: false, text: "Hello"),
          ImportedMessage(fromUser: true, text: "  "),
          ImportedMessage(fromUser: true, text: "Again"),
        ]),
      );

      final messages = records.whereType<MessageRecord>().toList();
      expect(messages, hasLength(3));
      expect(messages[0].role, MessageRole.user);
      expect(messages[0].addressees, ["@athena"]);
      expect(messages[1].role, MessageRole.assistant);
      expect(messages[1].author, "@athena");

      final parts = records
          .whereType<PartRecord>()
          .map((p) => (p.part as TextPart).text)
          .toList();
      expect(parts, ["Hi", "Hello", "Again"]);

      final ends = records.whereType<TurnEndRecord>().toList();
      expect(ends, hasLength(2));
      expect(ends[0].messageId, messages[1].id);
      expect(ends[1].messageId, messages[2].id);
      expect(ends.every((e) => e.reason == TurnEnd.done), isTrue);
    });

    test("merges consecutive messages of one side", () {
      final records = importer.recordsOf(
        conversation(const [
          ImportedMessage(fromUser: true, text: "one"),
          ImportedMessage(fromUser: false, text: "a"),
          ImportedMessage(fromUser: false, text: "b"),
        ]),
      );
      final parts = records
          .whereType<PartRecord>()
          .map((p) => (p.part as TextPart).text)
          .toList();
      expect(parts, ["one", "a\n\nb"]);
    });

    test("keeps the most recent 200 messages and notes the cut", () {
      final notes = <String>[];
      final records = importer.recordsOf(
        conversation([
          for (var i = 0; i < 250; i++)
            ImportedMessage(fromUser: i.isEven, text: "m$i"),
        ]),
        notes: notes,
      );
      final parts = records
          .whereType<PartRecord>()
          .map((p) => (p.part as TextPart).text)
          .toList();
      expect(parts, hasLength(ConversationImporter.maxMessages));
      expect(parts.first, "m50");
      expect(parts.last, "m249");
      expect(notes, contains("50 earlier message(s) cut"));
    });

    test("a single message larger than the byte cap is trimmed to fit", () {
      final notes = <String>[];
      final big = "x" * (ConversationImporter.maxTextBytes + 1000);
      final records = importer.recordsOf(
        conversation([ImportedMessage(fromUser: true, text: big)]),
        notes: notes,
      );
      final text = records
          .whereType<PartRecord>()
          .map((p) => (p.part as TextPart).text)
          .single;
      expect(utf8.encode(text).length, ConversationImporter.maxTextBytes);
      expect(notes, contains("a message was cut to fit"));
    });

    test("nothing textual yields no records", () {
      expect(
        importer.recordsOf(
          conversation(const [
            ImportedMessage(fromUser: true, text: "   "),
            ImportedMessage(fromUser: false, text: ""),
          ]),
        ),
        isEmpty,
      );
    });
  });

  group("a prompt", () {
    test("becomes a spec-shaped name and has a description", () async {
      expect(slugOf("My Skill!"), "my-skill");
      expect(slugOf("  "), "");
      final targets = _NoTargets();
      final importer = PromptImporter(targets);
      await importer.importSkill(
        const ImportedSkill(
          name: "My_Skill",
          body: "# Heading\n\nDoes a thing.",
          sourcePath: "/x/SKILL.md",
        ),
      );
      expect(targets.skill?.name, "my-skill");
      expect(targets.skill?.description, "Heading");
    });
  });
}

class _NoLedger implements ImportLedgerPort {
  const _NoLedger();

  @override
  bool has(ImportTool tool, String sourceId) => false;

  @override
  Future<void> record(ImportTool tool, String sourceId, {String? chat}) async {}

  @override
  String? projectAt(String folder) => null;

  @override
  Future<void> recordProject(String folder, String name) async {}
}

class _NoTargets implements ImportTargets {
  _NoTargets();

  ImportedSkill? skill;

  @override
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  }) async => const ProjectOutcome.failed();

  @override
  Future<ImportOutcome> addChat({
    required String? project,
    required String title,
    required List<ChatRecord> records,
  }) async => const ImportOutcome.skipped("none");

  @override
  Future<ImportOutcome> linkInstructions(
    ImportedInstructions instructions,
  ) async => const ImportOutcome.skipped("none");

  @override
  Future<ImportOutcome> appendProjectInstructions(
    ImportedInstructions instructions,
  ) async => const ImportOutcome.skipped("none");

  @override
  Future<ImportOutcome> addSkill(ImportedSkill skill) async {
    this.skill = skill;
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> addAgent(ImportedAgent agent) async =>
      const ImportOutcome.skipped("none");

  @override
  Future<ImportOutcome> addMcpServer(ImportedMcpServer server) async =>
      const ImportOutcome.skipped("none");

  @override
  Future<void> refresh() async {}
}
