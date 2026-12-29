import "dart:convert";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/sync/data_merge.dart" show WireFields;
import "package:entoli_core/model/tone.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart" show memoryConfig;

class _Writer implements RemoteWriter {
  final calls = <(SettingAddress, WireFields)>[];

  String? answer;

  @override
  Future<String?> writeRemote(SettingAddress at, WireFields fields) async {
    calls.add((at, fields));
    return answer;
  }
}

const _home = SettingsOrigin.device("home");

String _replicaFile(
  AppConfig config,
  String device, [
  List<String> rest = const [],
]) => p.joinAll([config.syncDir, device, ...rest]);

void main() {
  late AppConfig config;
  late AppData data;
  late SettingsRepo repo;
  late _Writer writer;

  setUp(() {
    config = memoryConfig();
    writer = _Writer();
    data = AppData(config, deviceId: "here", remoteWriter: writer);
    repo = SettingsRepo(data);
  });

  test("a chat reads its project, then the app, inside its origin", () async {
    await repo.write(
      SettingKeys.tone,
      Tone.kind,
      const SettingAddress.app(SettingsOrigin.here),
    );
    expect(
      repo.resolve(
        SettingKeys.tone,
        SettingAddress.chat(SettingsOrigin.here, "c1"),
      ),
      Tone.kind,
    );
    await repo.write(
      SettingKeys.tone,
      Tone.formal,
      SettingAddress.project(SettingsOrigin.here, project: "p"),
    );
    expect(
      repo.resolve(
        SettingKeys.tone,
        SettingAddress.chat(SettingsOrigin.here, "c1", project: "p"),
      ),
      Tone.formal,
    );
  });

  test("a key only projects hold follows the default project", () async {
    await repo.write(
      SettingKeys.description,
      "the default one",
      SettingAddress.project(SettingsOrigin.here),
    );
    expect(
      repo.resolve(
        SettingKeys.description,
        SettingAddress.project(SettingsOrigin.here, project: "other"),
      ),
      "the default one",
    );
    expect(
      repo.resolve(
        SettingKeys.description,
        const SettingAddress.app(SettingsOrigin.here),
      ),
      isNull,
    );
  });

  test("a paired device's own slot answers, not this device's", () async {
    data.connect("home");
    await repo.write(
      SettingKeys.appTheme,
      AppTheme.light,
      const SettingAddress.app(SettingsOrigin.here),
    );
    data.document(_home, DataNamespaces.settings)
      ..set(SettingKeys.appTheme, AppTheme.dark)
      ..set(SettingKeys.approveMode, ApproveMode.ask);
    await data.persist(_home, DataNamespaces.settings);

    expect(
      repo.resolve(SettingKeys.appTheme, const SettingAddress.app(_home)),
      AppTheme.dark,
    );
    expect(
      repo.resolve(
        SettingKeys.appTheme,
        const SettingAddress.app(SettingsOrigin.here),
      ),
      AppTheme.light,
    );
    // A chat's own `thisDevice` slot is its home device's, not ours.
    data
        .document(_home, DataNamespaces.chatMeta, project: "p", chat: "c1")
        .set(SettingKeys.approveMode, ApproveMode.ask);
    data
        .document(
          SettingsOrigin.here,
          DataNamespaces.chatMeta,
          project: "p",
          chat: "c1",
        )
        .set(SettingKeys.approveMode, ApproveMode.never);
    expect(
      repo.resolve(
        SettingKeys.approveMode,
        const SettingAddress.chat(_home, "c1", project: "p"),
      ),
      ApproveMode.ask,
    );
    expect(
      repo.resolve(
        SettingKeys.approveMode,
        SettingAddress.chat(SettingsOrigin.here, "c1", project: "p"),
      ),
      ApproveMode.never,
    );
  });

  test("a chat's total context is its home device's", () async {
    await repo.write(
      SettingKeys.totalContext,
      400000,
      const SettingAddress.app(SettingsOrigin.here),
    );
    data
        .document(_home, DataNamespaces.settings)
        .set(SettingKeys.totalContext, 1000000);
    await data.persist(_home, DataNamespaces.settings);

    expect(
      repo.resolve(
        SettingKeys.totalContext,
        const SettingAddress.chat(_home, "c1"),
      ),
      1000000,
    );
    expect(
      repo.resolve(
        SettingKeys.totalContext,
        SettingAddress.chat(SettingsOrigin.here, "c1"),
      ),
      400000,
    );
    expect(repo.appAt(_home).totalContext, 1000000);
    expect(repo.appAt(SettingsOrigin.here).totalContext, 400000);
  });

  test("away, the cached replica answers", () async {
    data
        .document(_home, DataNamespaces.settings)
        .set(SettingKeys.totalContext, 1000000);
    await data.persist(_home, DataNamespaces.settings);

    data.disconnect("home");
    expect(
      repo.resolve(SettingKeys.totalContext, const SettingAddress.app(_home)),
      1000000,
    );
  });

  test("away, a defaulted key falls back to the schema's own", () async {
    data.connect("home");
    data
        .document(_home, DataNamespaces.settings)
        .set(SettingKeys.approveMode, ApproveMode.ask);
    await data.persist(_home, DataNamespaces.settings);
    expect(
      repo.resolve(SettingKeys.approveMode, const SettingAddress.app(_home)),
      ApproveMode.ask,
    );

    data.disconnect("home");
    expect(
      repo.resolve(SettingKeys.approveMode, const SettingAddress.app(_home)),
      ApproveMode.auto,
    );
  });

  test(
    "away, a local key answers from this device at the same address",
    () async {
      // No key declares `away: local` yet: the policy is the schema's to
      // carry, so it is pinned on a declaration of its own.
      const setting = Setting<String>(
        "awayLocal",
        StringCodec(),
        reach: SettingReach.everyDevice,
        away: SettingAway.local,
      );
      await config.documents.write(
        config.settingsFile,
        jsonEncode({"awayLocal": "here"}),
      );
      data
          .document(_home, DataNamespaces.settings)
          .putRaw("awayLocal", "there");
      await data.persist(_home, DataNamespaces.settings);

      data.connect("home");
      expect(repo.resolve(setting, const SettingAddress.app(_home)), "there");
      data.disconnect("home");
      expect(repo.resolve(setting, const SettingAddress.app(_home)), "here");
      expect(repo.own(setting, const SettingAddress.app(_home)), "here");
    },
  );

  test("away, a whole view leaves a defaulted key at the schema's", () async {
    data.connect("home");
    data.document(_home, DataNamespaces.settings)
      ..set(SettingKeys.approveMode, ApproveMode.ask)
      ..set(SettingKeys.totalContext, 1000000);
    await data.persist(_home, DataNamespaces.settings);
    expect(repo.appAt(_home).approveMode, ApproveMode.ask);

    data.disconnect("home");
    expect(repo.appAt(_home).approveMode, ApproveMode.auto);
    expect(repo.appAt(_home).totalContext, 1000000);
  });

  test("a remote save sends only the keys its draft changed", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    final held = data.document(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    held
      ..putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home"))
      ..putRaw("keepOffline", true, stamp: const Stamp(at: 10, by: "home"));
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );

    final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
    draft.headless = true;
    draft.doc.set(SettingKeys.keepOffline, null);

    expect(await repo.writeAll(draft.doc, at), isNull);
    expect(writer.calls, hasLength(1));
    final (sentAt, fields) = writer.calls.single;
    expect(sentAt, at);
    // The group goes as one write, each key with the stamp the draft read it
    // at: `model` was not touched and stays out.
    expect(fields, {
      "keepOffline": {"v": null, "at": 10, "by": "home"},
      "headless": {"v": true},
    });
  });

  test("a key the owner moved since the draft was read is refused", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    final held = data.document(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    held.putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home"));
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );

    final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
    // The owner moved `model` on since the draft was read.
    held.putRaw("model", "m2", stamp: const Stamp(at: 20, by: "home"));
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    draft.headless = true;

    expect(
      await repo.writeAll(draft.doc, at),
      "model changed on home since this page was read",
    );
    expect(writer.calls, isEmpty);
  });

  test("a value this build cannot read on the owner is not cleared", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    final held = data.document(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    // A later build's value for a key this one reads as a bool.
    held.putRaw("keepOffline", "later", stamp: const Stamp(at: 10, by: "home"));
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );

    final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
    draft.doc.set(SettingKeys.keepOffline, null);
    draft.headless = true;

    expect(await repo.writeAll(draft.doc, at), isNull);
    expect(writer.calls.single.$2, {
      "headless": {"v": true},
    });
  });

  test("a document that read nothing from the owner goes as held", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    final held = data.document(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    held.putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home"));
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );

    // Built here, not copied from the owner's: it read nothing to conflict
    // with, and only the key it set moves.
    final built = ChatMeta(model: "m2");
    expect(await repo.writeAll(built.doc, at), isNull);
    expect(writer.calls.single.$2, {
      "model": {"v": "m2", "at": 10, "by": "home"},
    });
  });

  test("a paired device's shared key is sent to its owner", () async {
    data.connect("home");
    data
        .document(_home, DataNamespaces.settings)
        .set(SettingKeys.syncMcpServers, true);
    await data.persist(_home, DataNamespaces.settings);

    final result = await repo.write(
      SettingKeys.totalContext,
      1000000,
      const SettingAddress.app(_home),
    );
    expect(result.ok, isTrue);
    expect(writer.calls, hasLength(1));
    final (at, fields) = writer.calls.single;
    expect(at, const SettingAddress.app(_home));
    // The owner never held it here, so the write carries no read stamp.
    expect(fields, {
      SettingKeys.totalContext.key: {"v": 1000000},
    });

    writer.answer = "no room";
    final refused = await repo.write(
      SettingKeys.totalContext,
      900000,
      const SettingAddress.app(_home),
    );
    expect(refused.ok, isFalse);
    expect(refused.refused, "no room");
  });

  test("what is its own or unsynced is refused", () async {
    data.connect("home");
    final own = await repo.write(
      SettingKeys.appTheme,
      AppTheme.dark,
      const SettingAddress.app(_home),
    );
    expect(own.ok, isFalse);
    expect(own.refused, contains("own"));

    final unsynced = await repo.write(
      SettingKeys.deviceName,
      "renamed",
      const SettingAddress.app(_home),
    );
    expect(unsynced.ok, isFalse);

    // A publication gate is what an offer carries, not a refusal of its own:
    // a gated key is still refused by its reach.
    const at = SettingAddress.project(_home, project: "p");
    final gated = await repo.write(SettingKeys.mcpServersOff, ["r1"], at);
    expect(gated.ok, isFalse);
    expect(gated.refused, contains("own"));
    expect(writer.calls, isEmpty);
  });

  test("an away device is not written to", () async {
    final result = await repo.write(
      SettingKeys.totalContext,
      1000000,
      const SettingAddress.app(_home),
    );
    expect(result.ok, isFalse);
    expect(result.refused, contains("not connected"));
    expect(writer.calls, isEmpty);
  });

  test("a local write persists at once and tells the address", () async {
    var notified = 0;
    data.watch(
      SettingsOrigin.here,
      DataNamespaces.settings,
      onChange: () => notified++,
    );
    await repo.write(
      SettingKeys.totalContext,
      500000,
      const SettingAddress.app(SettingsOrigin.here),
    );
    expect(notified, 1);
    final json =
        jsonDecode(config.documents.read(config.settingsFile)!)
            as Map<String, Object?>;
    expect(json["totalContext"], 500000);
    expect((json["modified"]! as Map)["totalContext"], {
      "at": isA<int>(),
      "by": "here",
    });

    final chat = repo.chatAt(SettingsOrigin.here, project: "p", chat: "c1");
    chat.model = "m";
    await data.persist(
      SettingsOrigin.here,
      DataNamespaces.chatMeta,
      project: "p",
      chat: "c1",
    );
    expect(
      config.fs.file(config.metaFile("c1", project: "p")).existsSync(),
      isTrue,
    );
  });

  test(
    "a change made while a persist on the document is on its way is kept",
    () async {
      // The chat's directory is there already, so the write starts at once.
      config.fs
          .directory(p.dirname(config.metaFile("c1")))
          .createSync(recursive: true);
      final chat = repo.chatAt(SettingsOrigin.here, chat: "c1");
      chat.doc.putRaw(
        "contextWindows",
        <String, int>{},
        stamp: const Stamp(at: 1, by: "here"),
      );
      final published = data.persist(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        chat: "c1",
      );
      final saved = data.write(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        SettingKeys.model,
        "m",
        chat: "c1",
      );
      await Future.wait([published, saved]);

      final doc = data.document(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        chat: "c1",
      );
      expect(doc.read(SettingKeys.model), "m");
      expect(doc.raw["contextWindows"], isEmpty);
      final file =
          jsonDecode(config.documents.read(config.metaFile("c1"))!)
              as Map<String, Object?>;
      expect(file["model"], "m");
      expect(file["contextWindows"], isEmpty);
    },
  );

  test(
    "a persist of a document changing while the last write is on its way",
    () async {
      config.fs
          .directory(p.dirname(config.metaFile("c1")))
          .createSync(recursive: true);
      final saved = data.write(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        SettingKeys.model,
        "m",
        chat: "c1",
      );
      final doc = data.document(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        chat: "c1",
      );
      expect(doc.read(SettingKeys.model), "m");
      doc.putRaw(
        "contextWindows",
        <String, int>{},
        stamp: const Stamp(at: 2, by: "here"),
      );
      final published = data.persist(
        SettingsOrigin.here,
        DataNamespaces.chatMeta,
        chat: "c1",
      );
      await Future.wait([saved, published]);

      expect(doc.read(SettingKeys.model), "m");
      expect(doc.raw["contextWindows"], isEmpty);
      final file =
          jsonDecode(config.documents.read(config.metaFile("c1"))!)
              as Map<String, Object?>;
      expect(file["model"], "m");
      expect(file["contextWindows"], isEmpty);
    },
  );

  test(
    "a replica round-trips through its file, stamps and unknown keys with it",
    () async {
      final json = <String, Object?>{
        "totalContext": 1000000,
        "futureKey": {
          "nested": [1, 2],
        },
        "modified": {
          "totalContext": {"at": 123, "by": "home"},
        },
      };
      data.document(_home, DataNamespaces.settings)
        ..putRaw(
          "totalContext",
          1000000,
          stamp: const Stamp(at: 123, by: "home"),
        )
        ..putRaw("futureKey", {
          "nested": [1, 2],
        });
      await data.persist(_home, DataNamespaces.settings);
      final file = config.fs.file(
        _replicaFile(config, "home", ["settings", "settings.json"]),
      );
      expect(file.existsSync(), isTrue);
      expect(jsonDecode(file.readAsStringSync()), json);

      final fresh = SettingsRepo(AppData(config));
      expect(
        fresh.resolve(
          SettingKeys.totalContext,
          const SettingAddress.app(_home),
        ),
        1000000,
      );
      final doc = fresh.data.document(_home, DataNamespaces.settings);
      expect(doc.toJson()["futureKey"], {
        "nested": [1, 2],
      });
      expect((doc.toJson()["modified"]! as Map)["totalContext"], {
        "at": 123,
        "by": "home",
      });
    },
  );

  test(
    "a key is not written at a level its declaration does not hold",
    () async {
      const at = SettingAddress.chat(SettingsOrigin.here, "c1");
      final write = await repo.write(SettingKeys.totalContext, 1000000, at);
      expect(write.ok, isFalse);
      expect(write.refused, "totalContext is not a setting here");
      expect(
        data
            .document(SettingsOrigin.here, DataNamespaces.chatMeta, chat: "c1")
            .raw,
        isEmpty,
      );
      expect(
        await repo.putAll({SettingKeys.totalContext: 1000000}, at),
        "totalContext is not a setting here",
      );
      expect(repo.own(SettingKeys.totalContext, at), isNull);
    },
  );

  test("a value at a level a key does not hold is not read", () async {
    const at = SettingAddress.chat(SettingsOrigin.here, "c1");
    data
        .document(SettingsOrigin.here, DataNamespaces.chatMeta, chat: "c1")
        .putRaw("totalContext", 1000000, stamp: const Stamp(at: 5, by: "here"));
    await data.persist(
      SettingsOrigin.here,
      DataNamespaces.chatMeta,
      chat: "c1",
    );
    expect(repo.own(SettingKeys.totalContext, at), isNull);
    expect(
      repo.resolve(SettingKeys.totalContext, at),
      SettingKeys.totalContext.fallback,
    );
  });

  test(
    "an untimed key the draft never held is not the draft's to clear",
    () async {
      data.connect("home");
      const at = SettingAddress.chat(_home, "c1", project: "p");
      final held = data.document(
        _home,
        DataNamespaces.chatMeta,
        project: "p",
        chat: "c1",
      );
      final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
      // The owner's copy gains it untimed, after the draft was read.
      held.putRaw("headless", true);
      await data.persist(
        _home,
        DataNamespaces.chatMeta,
        project: "p",
        chat: "c1",
      );
      draft.model = "m1";
      expect(await repo.writeAll(draft.doc, at), isNull);
      expect(writer.calls.single.$2, {
        "model": {"v": "m1"},
      });
    },
  );

  test("a device coming or going tells its documents' watchers", () async {
    var told = 0;
    final stop = data.watch(
      _home,
      DataNamespaces.settings,
      onChange: () => told++,
    );
    data.connect("home");
    expect(told, 1);
    data.connect("home");
    expect(told, 1);
    data.disconnect("home");
    expect(told, 2);
    stop();
  });

  test("forgetting a device drops its replica from the cache", () async {
    data
        .document(_home, DataNamespaces.settings)
        .putRaw("totalContext", 1000000);
    await data.persist(_home, DataNamespaces.settings);
    data.forget("home");
    config.fs
        .directory(p.join(config.syncDir, "home"))
        .deleteSync(recursive: true);
    expect(data.has(_home, DataNamespaces.settings), isFalse);
    expect(repo.appAt(_home).totalContext, isNot(1000000));
  });

  test(
    "a project's replica is filed under its namespace and outlasts a restart",
    () async {
      data
          .document(_home, DataNamespaces.projectSettings, project: "work")
          .set(SettingKeys.turnMaxSteps, 20);
      await data.persist(
        _home,
        DataNamespaces.projectSettings,
        project: "work",
      );

      // One layout for every replica on disk: sync/<deviceId>/<namespace>/…
      expect(
        config.fs
            .file(
              _replicaFile(config, "home", ["projectSettings", "work.json"]),
            )
            .existsSync(),
        isTrue,
      );
      final fresh = SettingsRepo(AppData(config));
      expect(fresh.projectAt(_home, project: "work").turnMaxSteps, 20);
    },
  );

  test("an absent device's project answers its replica's cached keys, not its "
      "machine-bound ones", () async {
    data.document(_home, DataNamespaces.projectSettings, project: "work")
      ..set(SettingKeys.turnMaxSteps, 20)
      ..set(SettingKeys.sandbox, false);
    await data.persist(_home, DataNamespaces.projectSettings, project: "work");

    const at = SettingAddress.project(_home, project: "work");
    final fresh = AppData(config);
    final read = SettingsRepo(fresh);
    expect(read.projectAt(_home, project: "work").turnMaxSteps, 20);
    // What the device's own machine rules bind is the schema's while it is
    // away, not what the replica last held.
    expect(read.projectAt(_home, project: "work").sandbox, isNull);
    expect(read.resolve(SettingKeys.sandbox, at), true);

    fresh.connect("home");
    expect(read.projectAt(_home, project: "work").sandbox, isFalse);
    expect(read.resolve(SettingKeys.sandbox, at), false);
  });

  test("a chat's replica is held in memory only", () async {
    data
        .document(_home, DataNamespaces.chatMeta, project: "work", chat: "c1")
        .set(SettingKeys.keepOffline, true);
    await data.persist(
      _home,
      DataNamespaces.chatMeta,
      project: "work",
      chat: "c1",
    );

    expect(repo.chatAt(_home, project: "work", chat: "c1").keepOffline, isTrue);
    // A mirrored chat's settings are its home's, never filed here.
    expect(
      config.fs.directory(p.join(config.syncDir, "home")).existsSync(),
      isFalse,
    );
    final fresh = SettingsRepo(AppData(config));
    expect(
      fresh.chatAt(_home, project: "work", chat: "c1").keepOffline,
      isNull,
    );
  });
}
