import "dart:convert";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart" show replicaFile, tempConfig;

const _here = SettingsOrigin.here;
const _home = SettingsOrigin.device("home");

void main() {
  late AppConfig config;
  late AppData data;

  setUp(() {
    config = tempConfig();
    data = AppData(config, deviceId: "self");
  });

  test("files a document where its level says, a replica under its own "
      "namespace", () async {
    final paths = {
      const SettingAddress.app(_here): config.settingsFile,
      const SettingAddress.project(_here, project: "p"): config
          .projectSettingsFile(project: "p"),
      const SettingAddress.project(_here): config.projectSettingsFile(),
      const SettingAddress.chat(_here, "c1", project: "p"): config.metaFile(
        "c1",
        project: "p",
      ),
      const SettingAddress.app(_home): replicaFile(config, "home", [
        "settings",
        "settings.json",
      ]),
      const SettingAddress.project(_home, project: "p"): replicaFile(
        config,
        "home",
        ["projectSettings", "p.json"],
      ),
      const SettingAddress.project(_home): replicaFile(config, "home", [
        "projectSettings",
        "$defaultProjectDir.json",
      ]),
    };
    for (final MapEntry(key: at, value: path) in paths.entries) {
      await data.update(at, change: (doc) => doc.putRaw("k", "v"));
      expect(config.fs.file(path).existsSync(), isTrue, reason: "$at");
    }
  });

  test("holds a chat's settings of another device in memory alone", () async {
    const at = SettingAddress.chat(_home, "c1", project: "p");
    await data.update(at, change: (doc) => doc.putRaw("k", "v"));
    expect(data.document(at).raw["k"], "v");
    expect(
      config.fs.directory(replicaFile(config, "home")).existsSync(),
      false,
    );
    // Gone with the process that held it.
    expect(AppData(config, deviceId: "self").document(at).raw["k"], isNull);
  });

  test("refuses a name that would leave the directory it is filed in", () {
    for (final at in const [
      SettingAddress.project(_here, project: "../x"),
      SettingAddress.app(SettingsOrigin.device("..")),
      SettingAddress.chat(_here, "a/b"),
    ]) {
      expect(() => data.document(at), throwsArgumentError, reason: "$at");
    }
  });

  test("keeps its stamps and the device that made them to the file", () async {
    const at = SettingAddress.project(_here, project: "p");
    await data.update(
      at,
      change: (doc) =>
          doc.putRaw("k2", "w", stamp: const Stamp(at: 7, by: "home")),
    );
    final back = AppData(config, deviceId: "self").document(at);
    expect(back.rawOf("k2"), "w");
    expect(back.stampOf("k2"), const Stamp(at: 7, by: "home"));
    expect(back.by, "self");
    // A replica is another device's: a change made to it here is nobody's.
    expect(data.document(const SettingAddress.app(_home)).by, isNull);
  });

  test(
    "writes at one address land in order, and settle waits for them",
    () async {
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

  test(
    "forgetting a device drops its replica whole and leaves this device's own",
    () async {
      const replica = SettingAddress.app(_home);
      final kept = replicaFile(config, "home", ["settings", "settings.json"]);
      await data.update(replica, change: (doc) => doc.putRaw("k", "v"));
      await data.update(
        const SettingAddress.app(_here),
        change: (doc) => doc.putRaw("k", "v"),
      );
      final stray = replicaFile(config, "home", ["settings", "old.json"]);
      config.fs.file(stray).writeAsStringSync("{}");

      await data.forget("home");
      expect(data.document(replica).isEmpty, isTrue);
      expect(config.fs.file(kept).existsSync(), isFalse);
      // The folder and whatever else it held are nothing to keep.
      expect(
        config.fs.directory(replicaFile(config, "home")).existsSync(),
        isFalse,
      );
      expect(config.fs.file(config.settingsFile).existsSync(), isTrue);
    },
  );
}
