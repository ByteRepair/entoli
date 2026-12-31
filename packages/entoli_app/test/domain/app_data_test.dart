import "dart:convert";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart" show replicaFile, tempConfig;
import "../tracked_disk.dart";

const _here = SettingsOrigin.here;
const _home = SettingsOrigin.device("home");

void main() {
  late AppConfig config;
  late AppData data;

  setUp(() {
    config = tempConfig();
    data = AppData(config, deviceId: "self");
  });

  /// [dir] made, as making a project or a chat does: the store writes no
  /// document into a user project's or a chat's directory that is not there.
  void made(String dir) => config.fs.directory(dir).createSync(recursive: true);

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
    made(config.projectDir(project: "p"));
    made(config.chatDir("c1", project: "p"));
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
    made(config.projectDir(project: "p"));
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
      made(config.chatDir("c1"));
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

  group("a write that fails", () {
    const at = SettingAddress.app(_here);

    /// The next write of this device's settings file fails.
    void refuseNextWrite() {
      TrackedDisk.refuseWriteTo = config.settingsFile;
      addTearDown(() => TrackedDisk.refuseWriteTo = null);
    }

    Map<String, Object?> onDisk() =>
        jsonDecode(config.fs.file(config.settingsFile).readAsStringSync())
            as Map<String, Object?>;

    test("does not take a peer's write queued behind it", () async {
      refuseNextWrite();
      // Neither awaited: the peer's lands after the local one has failed and
      // put the document back.
      final local = data.update(at, change: (doc) => doc.putRaw("mine", "a"));
      final peer = data.update(
        at,
        change: (doc) =>
            doc.putRaw("theirs", "b", stamp: const Stamp(at: 7, by: "home")),
      );
      await expectLater(local, throwsStateError);
      await peer;
      expect(TrackedDisk.refuseWriteTo, isNull);

      final doc = data.document(at);
      expect(doc.rawOf("theirs"), "b");
      expect(doc.stampOf("theirs"), const Stamp(at: 7, by: "home"));
      expect(doc.has("mine"), isFalse);
      // The file, read past every cache, holds the same.
      expect(onDisk()["theirs"], "b");
      expect(onDisk().containsKey("mine"), isFalse);
      final fresh = AppData(config, deviceId: "self").document(at);
      expect(fresh.rawOf("theirs"), "b");
      expect(fresh.has("mine"), isFalse);
    });

    test("leaves the document not a copy", () async {
      await data.update(at, change: (doc) => doc.putRaw("k", "v"));
      refuseNextWrite();
      await expectLater(
        data.update(at, change: (doc) => doc.putRaw("k", "w")),
        throwsStateError,
      );
      final doc = data.document(at);
      expect(doc.isCopy, isFalse);
      expect(doc.rawOf("k"), "v");
      expect(onDisk()["k"], "v");
    });
  });

  test("a listener that throws does not fail the write", () async {
    const at = SettingAddress.app(_here);
    var toldAfter = 0;
    data
      ..watch(at, onChange: () => throw StateError("a listener's own bug"))
      ..watch(at, onChange: () => toldAfter++);
    await data.update(at, change: (doc) => doc.putRaw("k", "v"));
    expect(data.document(at).rawOf("k"), "v");
    final file =
        jsonDecode(config.fs.file(config.settingsFile).readAsStringSync())
            as Map<String, Object?>;
    expect(file["k"], "v");
    // Nor keeps the rest from being told.
    expect(toldAfter, 1);
  });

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
