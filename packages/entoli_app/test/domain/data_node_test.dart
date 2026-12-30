import "dart:convert";

import "package:crypto/crypto.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_log_node.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/data_node.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/document_node.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:file/file.dart" show FileMode, FileSystemException;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart" show tempConfig;

const _here = SettingsOrigin.here;
const _home = SettingsOrigin.device("home");

final _offline = const OfflineProject("home", "dir").name;
final _at = DateTime.utc(2026, 1, 1);

ChatRecord _message(String id) =>
    ChatRecord.message(id: id, role: MessageRole.user, createdAt: _at);

void main() {
  late AppConfig config;

  setUp(() {
    config = tempConfig();
  });

  DataHost host() => (config: config, deviceId: "self");

  group("a settings document", () {
    const app = DocumentNode(DataNamespace.settings);
    const project = DocumentNode(DataNamespace.projectSettings);
    const meta = DocumentNode(DataNamespace.chatMeta);

    test("is this device's own where it is here, and another's kept", () {
      expect(
        app.retention(const SettingAddress.app(_here)),
        DataRetention.owned,
      );
      expect(
        project.retention(const SettingAddress.project(_here)),
        DataRetention.owned,
      );
      expect(
        meta.retention(const SettingAddress.chat(_here, "c1")),
        DataRetention.owned,
      );
      expect(
        app.retention(const SettingAddress.app(_home)),
        DataRetention.kept,
      );
      expect(
        project.retention(const SettingAddress.project(_home, project: "p")),
        DataRetention.kept,
      );
      // A chat's files are its home device's: nothing of its settings is kept.
      expect(
        meta.retention(const SettingAddress.chat(_home, "c1")),
        DataRetention.memory,
      );
      expect(
        () => meta.path(config, const SettingAddress.chat(_home, "c1")),
        throwsArgumentError,
      );
    });

    test(
      "is filed where its level says, a replica under its own namespace",
      () {
        expect(
          app.path(config, const SettingAddress.app(_here)),
          config.settingsFile,
        );
        expect(
          project.path(
            config,
            const SettingAddress.project(_here, project: "p"),
          ),
          config.projectSettingsFile(project: "p"),
        );
        expect(
          project.path(config, const SettingAddress.project(_here)),
          config.projectSettingsFile(),
        );
        expect(
          meta.path(
            config,
            const SettingAddress.chat(_here, "c1", project: "p"),
          ),
          config.metaFile("c1", project: "p"),
        );
        expect(
          app.path(config, const SettingAddress.app(_home)),
          p.join(config.syncDir, "home", "settings", "settings.json"),
        );
        expect(
          project.path(
            config,
            const SettingAddress.project(_home, project: "p"),
          ),
          p.join(config.syncDir, "home", "projectSettings", "p.json"),
        );
        expect(
          project.path(config, const SettingAddress.project(_home)),
          p.join(
            config.syncDir,
            "home",
            "projectSettings",
            "$defaultProjectDir.json",
          ),
        );
      },
    );

    test("refuses a name that would leave the directory it is filed in", () {
      expect(
        () => project.path(
          config,
          const SettingAddress.project(_here, project: "../x"),
        ),
        throwsArgumentError,
      );
      expect(
        () => app.path(
          config,
          const SettingAddress.app(SettingsOrigin.device("..")),
        ),
        throwsArgumentError,
      );
      expect(
        () => meta.path(config, const SettingAddress.chat(_here, "a/b")),
        throwsArgumentError,
      );
    });

    test("keeps its stamps and the device that made them to the file", () {
      const at = SettingAddress.project(_here, project: "p");
      final doc = SettingsDocument(json: const {"k": "v"}, by: "self")
        ..putRaw("k2", "w", stamp: const Stamp(at: 7, by: "home"));
      final text = project.encode(doc, at);
      final back = project.decode(host(), text, at);
      expect(back.toJson(), doc.toJson());
      expect(back.stampOf("k2"), const Stamp(at: 7, by: "home"));
      expect(back.by, "self");
      // A replica is another device's: a change made to it here is nobody's.
      final replica = const SettingAddress.app(_home);
      expect(app.decode(host(), null, replica).by, isNull);
      expect(
        app.decode(host(), null, const SettingAddress.app(_here)).by,
        "self",
      );
    });

    test(
      "writes where it says, and drops another device's replica whole",
      () async {
        final path = app.path(config, const SettingAddress.app(_home));
        await app.write(host(), const SettingAddress.app(_home), "{}");
        expect(config.fs.file(path).readAsStringSync(), "{}");
        final mine = config.settingsFile;
        await app.write(host(), const SettingAddress.app(_here), "{}");
        final stray = p.join(config.syncDir, "home", "settings", "old.json");
        config.fs.file(stray).writeAsStringSync("{}");

        await app.forget(host(), "home");
        expect(config.fs.file(path).existsSync(), isFalse);
        expect(config.fs.file(stray).existsSync(), isFalse);
        expect(config.fs.file(mine).existsSync(), isTrue);
      },
    );
  });

  group("a chat log", () {
    const log = ChatLogNode();

    test("is addressed by its project, a kept copy by the device it is of", () {
      expect(ChatLogNode.address("c1"), const SettingAddress.chat(_here, "c1"));
      expect(
        ChatLogNode.address("c1", project: "p"),
        const SettingAddress.chat(_here, "c1", project: "p"),
      );
      expect(
        ChatLogNode.address("c1", project: _offline),
        SettingAddress.chat(_home, "c1", project: _offline),
      );
    });

    test("is filed for this device and for a copy kept, never for a mirror", () {
      const mine = SettingAddress.chat(_here, "c1");
      final kept = SettingAddress.chat(_home, "c1", project: _offline);
      expect(log.retention(mine), DataRetention.owned);
      expect(log.retention(kept), DataRetention.kept);
      expect(log.path(config, mine), config.convFile("c1"));
      expect(log.path(config, kept), config.convFile("c1", project: _offline));
      expect(
        log.path(config, ChatLogNode.address("c1", project: "p")),
        config.convFile("c1", project: "p"),
      );
      // A chat of a paired device is its home device's, unless a copy of it is
      // kept here; nor is a document's address a log's.
      expect(
        () => log.retention(const SettingAddress.chat(_home, "c1")),
        throwsArgumentError,
      );
      expect(
        () => log.retention(
          SettingAddress.chat(_home, "c1", project: "offline~other~dir"),
        ),
        throwsArgumentError,
      );
      expect(
        () => log.retention(const SettingAddress.app(_here)),
        throwsArgumentError,
      );
      // A chat id that would leave the directory it is filed in.
      expect(
        () => log.path(config, ChatLogNode.address("a/b")),
        throwsArgumentError,
      );
    });

    test(
      "appends to the end of the file and drops a half-written line",
      () async {
        final at = ChatLogNode.address("c1");
        final file = config.fs.file(log.path(config, at));
        expect(await log.read(host(), at), isEmpty);
        // Nothing makes the chat's directory: an append follows the write that
        // made it.
        await expectLater(
          log.append(host(), at, [_message("m1")]),
          throwsA(isA<FileSystemException>()),
        );
        config.fs.directory(p.dirname(file.path)).createSync(recursive: true);
        await log.append(host(), at, [_message("m1")]);
        await log.append(host(), at, [_message("m2")]);
        expect(await log.read(host(), at), [_message("m1"), _message("m2")]);
        // A kill mid-append leaves a line that will not parse: what came before
        // it stands, and the broken line is gone.
        file.writeAsStringSync("{\"half\":", mode: FileMode.append);
        expect(await log.read(host(), at), [_message("m1"), _message("m2")]);
      },
    );

    test("writes a log anew in place of what it held, and drops it", () async {
      final at = ChatLogNode.address("c1");
      final file = config.fs.file(log.path(config, at));
      config.fs.directory(p.dirname(file.path)).createSync(recursive: true);
      await log.append(host(), at, [_message("m1"), _message("m2")]);
      await log.replace(host(), at, [_message("m3")]);
      expect(await log.read(host(), at), [_message("m3")]);
      expect(file.readAsLinesSync(), hasLength(1));
      await log.remove(host(), at);
      expect(file.existsSync(), isFalse);
      // Nothing where there is none.
      await log.remove(host(), at);
    });

    test("names a log whole, and a prefix only by the lines it shares", () {
      final records = [_message("m1"), _message("m2")];
      expect(
        ChatLogNode.hash(records),
        sha256.convert(utf8.encode(encodeLog(records))).toString(),
      );
      expect(ChatLogNode.begins(records, 0, null), isTrue);
      expect(ChatLogNode.begins(records, 2, ChatLogNode.hash(records)), isTrue);
      expect(
        ChatLogNode.begins(records, 1, ChatLogNode.hash(records.take(1))),
        isTrue,
      );
      expect(
        ChatLogNode.begins(records, 2, ChatLogNode.hash(records.take(1))),
        isFalse,
      );
      expect(
        ChatLogNode.begins(records, 3, ChatLogNode.hash(records)),
        isFalse,
      );
      expect(ChatLogNode.begins(records, 1, null), isFalse);
    });
  });

  group("the data store", () {
    test(
      "turns at one address land in order, and settle waits for them",
      () async {
        final data = AppData(config, deviceId: "self");
        final at = ChatLogNode.address("c1");
        config.fs
            .directory(p.dirname(const ChatLogNode().path(config, at)))
            .createSync(recursive: true);
        // Not awaited: the rewrite lands after both appends, never between them.
        final writes = [
          data.appendLog(at, [_message("m1")]),
          data.appendLog(at, [_message("m2")]),
          data.rewriteLog(at, [_message("m3")]),
        ];
        await data.settle();
        await Future.wait(writes);
        expect(await data.log(at), [_message("m3")]);

        await data.removeLog(at);
        expect(
          config.fs.file(const ChatLogNode().path(config, at)).existsSync(),
          isFalse,
        );
        // An append of nothing is no write, and no file either.
        await data.appendLog(at, const []);
        expect(
          config.fs.file(const ChatLogNode().path(config, at)).existsSync(),
          isFalse,
        );
      },
    );

    test("holds a chat's settings of another device in memory alone", () async {
      final data = AppData(config, deviceId: "self");
      const at = SettingAddress.chat(_home, "c1");
      await data.update(at, change: (doc) => doc.putRaw("k", "v"));
      expect(data.has(at), isTrue);
      expect(
        () => const DocumentNode(DataNamespace.chatMeta).path(config, at),
        throwsArgumentError,
      );
      // Gone with the process that held it.
      expect(AppData(config, deviceId: "self").has(at), isFalse);
    });

    test(
      "forgetting a device drops its replica and leaves this device's own",
      () async {
        final data = AppData(config, deviceId: "self");
        const replica = SettingAddress.app(_home);
        final kept = const DocumentNode(
          DataNamespace.settings,
        ).path(config, replica);
        config.fs.directory(p.dirname(kept)).createSync(recursive: true);
        await config.documents.write(kept, "{}");
        await config.documents.write(config.settingsFile, "{}");
        final stray = p.join(config.syncDir, "home", "leftover.json");
        config.fs.file(stray).writeAsStringSync("{}");
        expect(data.has(replica), isTrue);

        await data.forget("home");
        expect(data.has(replica), isFalse);
        expect(config.fs.file(kept).existsSync(), isFalse);
        // The folder and whatever else it held are nothing to keep.
        expect(
          config.fs.directory(p.join(config.syncDir, "home")).existsSync(),
          isFalse,
        );
        expect(config.fs.file(stray).existsSync(), isFalse);
        expect(config.fs.file(config.settingsFile).existsSync(), isTrue);
      },
    );
  });
}
