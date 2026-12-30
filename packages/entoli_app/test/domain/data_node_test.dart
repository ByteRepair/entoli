import "dart:convert";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/data_node.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/document_node.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart" show replicaFile, tempConfig;

const _here = SettingsOrigin.here;
const _home = SettingsOrigin.device("home");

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
          replicaFile(config, "home", ["settings", "settings.json"]),
        );
        expect(
          project.path(
            config,
            const SettingAddress.project(_home, project: "p"),
          ),
          replicaFile(config, "home", ["projectSettings", "p.json"]),
        );
        expect(
          project.path(config, const SettingAddress.project(_home)),
          replicaFile(config, "home", [
            "projectSettings",
            "$defaultProjectDir.json",
          ]),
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
        final stray = replicaFile(config, "home", ["settings", "old.json"]);
        config.fs.file(stray).writeAsStringSync("{}");

        await app.forget(host(), "home");
        expect(config.fs.file(path).existsSync(), isFalse);
        expect(config.fs.file(stray).existsSync(), isFalse);
        expect(config.fs.file(mine).existsSync(), isTrue);
      },
    );
  });

  group("the data store", () {
    test(
      "writes at one address land in order, and settle waits for them",
      () async {
        final data = AppData(config, deviceId: "self");
        const at = SettingAddress.chat(_here, "c1");
        final file = config.fs.file(config.metaFile("c1"));
        Future<void> add(int n) => data.update(
          at,
          change: (doc) => doc.putRaw("k", [...?(doc.rawOf("k") as List?), n]),
        );
        // Not awaited: each lands on what the one before it left.
        final writes = [add(1), add(2), add(3)];
        await data.settle();
        expect((jsonDecode(file.readAsStringSync()) as Map)["k"], [1, 2, 3]);
        await Future.wait(writes);
        // A removal lands after the write already on its way.
        final removed = [add(4), data.remove(at)];
        await data.settle();
        expect(file.existsSync(), isFalse);
        await Future.wait(removed);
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
        final stray = replicaFile(config, "home", ["leftover.json"]);
        config.fs.file(stray).writeAsStringSync("{}");
        expect(data.has(replica), isTrue);

        await data.forget("home");
        expect(data.has(replica), isFalse);
        expect(config.fs.file(kept).existsSync(), isFalse);
        // The folder and whatever else it held are nothing to keep.
        expect(
          config.fs.directory(replicaFile(config, "home")).existsSync(),
          isFalse,
        );
        expect(config.fs.file(stray).existsSync(), isFalse);
        expect(config.fs.file(config.settingsFile).existsSync(), isTrue);
      },
    );
  });
}
