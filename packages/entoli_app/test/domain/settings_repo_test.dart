import "dart:convert";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/sync/data_merge.dart" show WireFields;
import "package:entoli_core/model/tone.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart" show memoryConfig, replicaFile, settingsIn;

class _Writer implements RemoteWriter {
  final calls = <(SettingAddress, WireFields)>[];

  String? answer;

  @override
  Future<String?> writeRemote(SettingAddress at, WireFields fields) async {
    calls.add((at, fields));
    return answer;
  }

  @override
  String named(String deviceId) => deviceId;
}

const _home = SettingsOrigin.device("home");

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

  /// [dir] made, as making a project or a chat does: the store writes no
  /// document into a user project's or a chat's directory that is not there.
  void made(String dir) => config.fs.directory(dir).createSync(recursive: true);

  test("the default project's directory name is the default project", () {
    const here = SettingsOrigin.here;
    expect(
      SettingAddress.project(here, project: "default"),
      SettingAddress.project(here),
    );
    expect(
      SettingAddress.chat(here, "c", project: "default"),
      SettingAddress.chat(here, "c"),
    );
    expect(
      SettingAddress(here, SettingScope.project, project: "default").project,
      isNull,
    );
  });

  test("a chat reads its project, then the app, inside its origin", () async {
    made(config.projectDir(project: "p"));
    await repo.putAll({
      SettingKeys.tone: Tone.kind,
    }, const SettingAddress.app(SettingsOrigin.here));
    expect(
      repo.resolve(
        SettingKeys.tone,
        SettingAddress.chat(SettingsOrigin.here, "c1"),
      ),
      Tone.kind,
    );
    await repo.putAll({
      SettingKeys.tone: Tone.formal,
    }, SettingAddress.project(SettingsOrigin.here, project: "p"));
    expect(
      repo.resolve(
        SettingKeys.tone,
        SettingAddress.chat(SettingsOrigin.here, "c1", project: "p"),
      ),
      Tone.formal,
    );
  });

  test("a key only projects hold follows the default project", () async {
    await repo.putAll({
      SettingKeys.description: "the default one",
    }, SettingAddress.project(SettingsOrigin.here));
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
    await repo.putAll({
      SettingKeys.appTheme: AppTheme.light,
    }, const SettingAddress.app(SettingsOrigin.here));
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc
        ..set(SettingKeys.appTheme, AppTheme.dark)
        ..set(SettingKeys.approveMode, ApproveMode.ask),
    );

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
        .document(SettingAddress.chat(_home, "c1", project: "p"))
        .set(SettingKeys.approveMode, ApproveMode.ask);
    data
        .document(SettingAddress.chat(SettingsOrigin.here, "c1", project: "p"))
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
    await repo.putAll({
      SettingKeys.totalContext: 400000,
    }, const SettingAddress.app(SettingsOrigin.here));
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc.set(SettingKeys.totalContext, 1000000),
    );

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
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc.set(SettingKeys.totalContext, 1000000),
    );

    data.disconnect("home");
    expect(
      repo.resolve(SettingKeys.totalContext, const SettingAddress.app(_home)),
      1000000,
    );
  });

  test("away, a defaulted key resolves to the schema's own", () async {
    data.connect("home");
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc.set(SettingKeys.approveMode, ApproveMode.ask),
    );
    const at = SettingAddress.app(_home);
    expect(repo.resolve(SettingKeys.approveMode, at), ApproveMode.ask);

    data.disconnect("home");
    expect(repo.resolve(SettingKeys.approveMode, at), ApproveMode.auto);
  });

  test("away, a whole view leaves a defaulted key at the schema's", () async {
    data.connect("home");
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc
        ..set(SettingKeys.approveMode, ApproveMode.ask)
        ..set(SettingKeys.totalContext, 1000000),
    );
    expect(repo.appAt(_home).approveMode, ApproveMode.ask);

    data.disconnect("home");
    expect(repo.appAt(_home).approveMode, ApproveMode.auto);
    expect(repo.appAt(_home).totalContext, 1000000);
  });

  test("a remote save sends only the keys its draft changed", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    await data.update(
      at,
      change: (doc) => doc
        ..putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home"))
        ..putRaw("keepOffline", true, stamp: const Stamp(at: 10, by: "home")),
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

  test("a key the owner moved since the draft was read stands, and is refused "
      "only where the draft changed it", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    await data.update(
      at,
      change: (doc) =>
          doc.putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home")),
    );

    final untouched = repo.chatAt(_home, project: "p", chat: "c1").copy();
    final edited = repo.chatAt(_home, project: "p", chat: "c1").copy();
    // The owner moved `model` on since the drafts were read.
    await data.update(
      at,
      change: (doc) =>
          doc.putRaw("model", "m2", stamp: const Stamp(at: 20, by: "home")),
    );

    // A draft that never touched `model` leaves the owner's newer value.
    untouched.headless = true;
    expect(await repo.writeAll(untouched.doc, at), isNull);
    expect(writer.calls.single.$2, {
      "headless": {"v": true},
    });

    // One that changed it is told its page is stale.
    edited.model = "m3";
    expect(
      await repo.writeAll(edited.doc, at),
      "model changed on home since this page was read",
    );
    expect(writer.calls, hasLength(1));

    // This device's own last write is no change to refuse over.
    await data.update(
      at,
      change: (doc) =>
          doc.putRaw("model", "m4", stamp: const Stamp(at: 30, by: "here")),
    );
    expect(await repo.writeAll(edited.doc, at), isNull);
    expect(writer.calls.last.$2, {
      "model": {"v": "m3", "at": 10, "by": "home"},
    });
  });

  test("a value this build cannot read on the owner is not cleared", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    // A later build's value for a key this one reads as a bool.
    await data.update(
      at,
      change: (doc) => doc.putRaw(
        "keepOffline",
        "later",
        stamp: const Stamp(at: 10, by: "home"),
      ),
    );

    final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
    draft.doc.set(SettingKeys.keepOffline, null);
    draft.headless = true;

    expect(await repo.writeAll(draft.doc, at), isNull);
    expect(writer.calls.single.$2, {
      "headless": {"v": true},
    });
  });

  test("a key the owner moved to a later build's value is refused", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    await data.update(
      at,
      change: (doc) => doc.putRaw(
        "keepOffline",
        "later",
        stamp: const Stamp(at: 10, by: "home"),
      ),
    );

    final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
    await data.update(
      at,
      change: (doc) => doc.putRaw(
        "keepOffline",
        "later2",
        stamp: const Stamp(at: 20, by: "home"),
      ),
    );
    draft.doc.set(SettingKeys.keepOffline, null);
    draft.headless = true;

    expect(
      await repo.writeAll(draft.doc, at),
      "keepOffline changed on home since this page was read",
    );
    expect(writer.calls, isEmpty);
  });

  test("a document that read nothing from the owner goes as held", () async {
    data.connect("home");
    const at = SettingAddress.chat(_home, "c1", project: "p");
    await data.update(
      at,
      change: (doc) =>
          doc.putRaw("model", "m1", stamp: const Stamp(at: 10, by: "home")),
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
    await data.update(
      SettingAddress.app(_home),
      change: (doc) => doc.set(SettingKeys.syncMcpServers, true),
    );

    final result = await repo.putAll({
      SettingKeys.totalContext: 1000000,
    }, const SettingAddress.app(_home));
    expect(result, isNull);
    expect(writer.calls, hasLength(1));
    final (at, fields) = writer.calls.single;
    expect(at, const SettingAddress.app(_home));
    // The owner never held it here, so the write carries no read stamp.
    expect(fields, {
      SettingKeys.totalContext.key: {"v": 1000000},
    });

    writer.answer = "no room";
    final refused = await repo.putAll({
      SettingKeys.totalContext: 900000,
    }, const SettingAddress.app(_home));
    expect(refused, "no room");
  });

  test("what is its own or unsynced is refused", () async {
    data.connect("home");
    final own = await repo.putAll({
      SettingKeys.appTheme: AppTheme.dark,
    }, const SettingAddress.app(_home));
    expect(own, "appTheme is home's own; it can only be changed there");

    final unsynced = await repo.putAll({
      SettingKeys.deviceName: "renamed",
    }, const SettingAddress.app(_home));
    expect(unsynced, "deviceName is home's own; it can only be changed there");

    // A publication gate is what an offer carries, not a refusal of its own:
    // a gated key is still refused by its reach.
    const at = SettingAddress.project(_home, project: "p");
    final gated = await repo.putAll({
      SettingKeys.mcpServersOff: ["r1"],
    }, at);
    expect(gated, "mcpServersOff is home's own; it can only be changed there");
    expect(writer.calls, isEmpty);
  });

  test("a key merged item by item is not sent to its owner whole", () async {
    data.connect("home");
    final refused = await repo.putAll({
      SettingKeys.profile: const Profile(name: "Ann"),
    }, const SettingAddress.app(_home));
    expect(refused, "profile syncs item by item and cannot be written whole");
    expect(writer.calls, isEmpty);
    // This device's own is its to write.
    expect(
      await repo.putAll({
        SettingKeys.profile: const Profile(name: "Ann"),
      }, const SettingAddress.app(SettingsOrigin.here)),
      isNull,
    );
    expect(repo.appAt(SettingsOrigin.here).profile?.name, "Ann");
  });

  test("an away device is not written to", () async {
    final result = await repo.putAll({
      SettingKeys.totalContext: 1000000,
    }, const SettingAddress.app(_home));
    expect(result, contains("not connected"));
    expect(writer.calls, isEmpty);
  });

  test("a local write persists at once and tells the address", () async {
    var notified = 0;
    data.watch(
      SettingAddress.app(SettingsOrigin.here),
      onChange: () => notified++,
    );
    await repo.putAll({
      SettingKeys.totalContext: 500000,
    }, const SettingAddress.app(SettingsOrigin.here));
    expect(notified, 1);
    final json =
        jsonDecode(config.documents.read(config.settingsFile)!)
            as Map<String, Object?>;
    expect(json["totalContext"], 500000);
    expect((json["modified"]! as Map)["totalContext"], {
      "at": isA<int>(),
      "by": "here",
    });

    made(config.chatDir("c1", project: "p"));
    final chat = repo.chatAt(SettingsOrigin.here, project: "p", chat: "c1");
    await data.update(
      SettingAddress.chat(SettingsOrigin.here, "c1", project: "p"),
      change: (_) => chat.model = "m",
    );
    expect(
      config.fs.file(config.metaFile("c1", project: "p")).existsSync(),
      isTrue,
    );
  });

  // Two changes of one document crossing, in either order: the second lands
  // after the first, on the document the two share, and the document and its
  // file both end with what each made. Each case answers the document it
  // checks once everything has settled.
  const chatAt = SettingAddress.chat(SettingsOrigin.here, "c1");
  void setModel(SettingsDocument doc) => doc.setAll({SettingKeys.model: "m"});
  void putWindows(SettingsDocument doc) => doc.putRaw(
    "contextWindows",
    <String, int>{},
    stamp: const Stamp(at: 1, by: "here"),
  );
  final crossings = <String, Future<SettingsDocument> Function()>{
    "a change made while another on the document is on its way is kept":
        () async {
          // Neither awaited: the model lands behind the windows' write.
          final first = data.update(chatAt, change: putWindows);
          final second = data.update(chatAt, change: setModel);
          await data.settle();
          await Future.wait([first, second]);
          return data.document(chatAt);
        },
    "a change queued while the last write is on its way lands on the "
        "document that write held": () async {
      final first = data.update(chatAt, change: setModel);
      final doc = data.document(chatAt);
      expect(doc.read(SettingKeys.model), "m");
      final second = data.update(chatAt, change: putWindows);
      await data.settle();
      await Future.wait([first, second]);
      // One document for the address throughout, holding both.
      expect(identical(data.document(chatAt), doc), isTrue);
      return doc;
    },
  };
  for (final MapEntry(key: name, value: cross) in crossings.entries) {
    test(name, () async {
      // The chat's directory is there already, so a write starts at once.
      made(config.chatDir("c1"));
      final doc = await cross();
      expect(doc.read(SettingKeys.model), "m");
      expect(doc.raw["contextWindows"], isEmpty);
      final file =
          jsonDecode(config.documents.read(config.metaFile("c1"))!)
              as Map<String, Object?>;
      expect(file["model"], "m");
      expect(file["contextWindows"], isEmpty);
    });
  }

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
      await data.update(
        SettingAddress.app(_home),
        change: (doc) => doc
          ..putRaw(
            "totalContext",
            1000000,
            stamp: const Stamp(at: 123, by: "home"),
          )
          ..putRaw("futureKey", {
            "nested": [1, 2],
          }),
      );
      final file = config.fs.file(
        replicaFile(config, "home", ["settings", "settings.json"]),
      );
      expect(file.existsSync(), isTrue);
      expect(jsonDecode(file.readAsStringSync()), json);

      final fresh = settingsIn(config);
      expect(
        fresh.resolve(
          SettingKeys.totalContext,
          const SettingAddress.app(_home),
        ),
        1000000,
      );
      final doc = fresh.data.document(SettingAddress.app(_home));
      expect(doc.toJson()["futureKey"], {
        "nested": [1, 2],
      });
      expect((doc.toJson()["modified"]! as Map)["totalContext"], {
        "at": 123,
        "by": "home",
      });
    },
  );

  test("a key is neither written nor read at a level its declaration does "
      "not hold", () async {
    const at = SettingAddress.chat(SettingsOrigin.here, "c1");
    expect(
      await repo.putAll({SettingKeys.totalContext: 1000000}, at),
      "totalContext is not a setting here",
    );
    expect(data.document(at).raw, isEmpty);
    expect(repo.own(SettingKeys.totalContext, at), isNull);

    // A value held there all the same is not read.
    made(config.chatDir("c1"));
    await data.update(
      at,
      change: (doc) => doc.putRaw(
        "totalContext",
        1000000,
        stamp: const Stamp(at: 5, by: "here"),
      ),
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
      final draft = repo.chatAt(_home, project: "p", chat: "c1").copy();
      // The owner's copy gains it untimed, after the draft was read.
      await data.update(at, change: (doc) => doc.putRaw("headless", true));
      draft.model = "m1";
      expect(await repo.writeAll(draft.doc, at), isNull);
      expect(writer.calls.single.$2, {
        "model": {"v": "m1"},
      });
    },
  );

  test("a device coming or going tells its documents' watchers", () async {
    var told = 0;
    final stop = data.watch(SettingAddress.app(_home), onChange: () => told++);
    data.connect("home");
    expect(told, 1);
    data.connect("home");
    expect(told, 1);
    data.disconnect("home");
    expect(told, 2);
    stop();
  });

  test(
    "a project's replica is filed under its namespace and outlasts a restart",
    () async {
      await data.update(
        SettingAddress.project(_home, project: "work"),
        change: (doc) => doc.set(SettingKeys.turnMaxSteps, 20),
      );

      // One layout for every replica on disk: sync/<deviceId>/<namespace>/…
      expect(
        config.fs
            .file(replicaFile(config, "home", ["projectSettings", "work.json"]))
            .existsSync(),
        isTrue,
      );
      final fresh = settingsIn(config);
      expect(fresh.projectAt(_home, project: "work").turnMaxSteps, 20);
    },
  );

  test("an absent device's project answers its replica's cached keys, not its "
      "machine-bound ones", () async {
    await data.update(
      SettingAddress.project(_home, project: "work"),
      change: (doc) => doc
        ..set(SettingKeys.turnMaxSteps, 20)
        ..set(SettingKeys.sandbox, false),
    );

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
    await data.update(
      SettingAddress.chat(_home, "c1", project: "work"),
      change: (doc) => doc.set(SettingKeys.keepOffline, true),
    );

    expect(repo.chatAt(_home, project: "work", chat: "c1").keepOffline, isTrue);
    // A mirrored chat's settings are its home's, never filed here.
    expect(
      config.fs.directory(p.join(config.syncDir, "home")).existsSync(),
      isFalse,
    );
    final fresh = settingsIn(config);
    expect(
      fresh.chatAt(_home, project: "work", chat: "c1").keepOffline,
      isNull,
    );
  });
}
