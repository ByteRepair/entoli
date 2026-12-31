import "dart:async";
import "dart:convert";
import "dart:io";

import "package:entoli_app/data/sync/offline_copy.dart";
import "package:entoli_app/data/sync/offline_home.dart";
import "package:entoli_app/data/sync/offline_link.dart";
import "package:entoli_app/data/sync/sync_hub.dart";
import "package:clock/clock.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:file/local.dart";
import "package:flutter/foundation.dart" show listEquals;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart" show FakeBackend, FakeDeviceRegistry, loopbackPair;
import "../../harness.dart";

/// Chats kept for when their device is away, between two real hubs over a
/// loopback and two real data directories.
void main() {
  late Directory root;
  late _Device home;
  late _Device away;
  late Future<void> Function() disconnect;

  setUp(() async {
    root = await Directory.systemTemp.createTemp("offline-chats-test");
    home = await _Device.create(p.join(root.path, "home"));
    away = await _Device.create(p.join(root.path, "away"));
  });

  tearDown(() async {
    await home.hub.dispose();
    await away.hub.dispose();
    await root.delete(recursive: true);
  });

  Future<void> connect({
    _Device? to,
    bool again = false,
    void Function(int bytes)? sends,
  }) async {
    final peer = to ?? home;
    final (a, b) = loopbackPair();
    if (sends != null) a.watchSends(sends);
    disconnect = () async {
      await a.close();
      await until(
        () =>
            !away.hub.isDeviceOnline(peer.id) &&
            !peer.hub.isDeviceOnline(away.id),
      );
    };
    final psk = generatePsk();
    final ends = [
      peer.hub.establishForTest(
        link: a,
        weOffered: true,
        psk: psk,
        knownDeviceId: again ? away.id : null,
      ),
      away.hub.establishForTest(
        link: b,
        weOffered: false,
        psk: psk,
        knownDeviceId: again ? peer.id : null,
      ),
    ];
    if (!again) {
      for (final hub in [peer.hub, away.hub]) {
        await until(() => hub.pairing.value?.stage == PairingStage.confirming);
        hub.confirmPairing(true);
      }
    }
    await Future.wait(ends);
  }

  /// A chat of [home]'s that [away] has a copy of, the two apart.
  Future<void> keptAndApart({bool? keepOffline = true}) async {
    await home.start(keepOffline: keepOffline);
    await connect();
    await until(() => away.keeps);
    await disconnect();
  }

  test("a chat told to be kept is, and is read with its device away", () async {
    await home.start();
    await home.write("notes/plan.txt", "the plan");
    await connect();
    await until(() => away.keeps);
    expect(await away.said(), isEmpty, reason: "online, it is a mirror");

    await disconnect();
    expect(await away.said(), ["m1", "m2"]);
    expect(away.read("notes/plan.txt"), "the plan");
    expect(away.entry.local, isTrue);
  });

  test("a chat's files say how far they have got, there and back", () async {
    final seen = <CopyProgress>[];
    away.hub.copyProgress.addListener(() {
      if (away.hub.copyProgress.value[_chat] case final now?) seen.add(now);
    });
    Set<TransferDirection> directions() => {for (final s in seen) s.direction};

    await home.start();
    await home.write("a.txt", "a" * 300);
    await home.write("b.txt", "b" * 100);
    await connect();
    await until(() => away.keeps && away.hub.copyProgress.value.isEmpty);
    expect(directions(), {TransferDirection.download});
    expect(seen.first.percent, 0);
    expect(seen.last.percent, 100);
    expect([
      for (final s in seen) s.percent,
    ], orderedEquals([for (final s in seen) s.percent]..sort()));

    await disconnect();
    seen.clear();
    await away.write("a.txt", "changed");
    await away.say("theirs");
    await connect(again: true);
    await until(() => !away.entry.local && away.hub.copyProgress.value.isEmpty);
    expect(seen.first, (direction: TransferDirection.upload, percent: 0));
    expect(seen, contains((direction: TransferDirection.upload, percent: 100)));
  });

  test("a chat is kept by default only where the device says so", () async {
    await home.start(keepOffline: null);
    await home.start(id: "told", keepOffline: true);
    await connect();
    await until(() => away.hub.remotes.value.any((e) => e.kept));
    expect(away.keeps, isFalse);

    away.keepByDefault = true;
    away.hub.keepByDefaultChanged();
    await until(() => away.keeps);

    // And one said to be off is not, whatever the device says.
    await home.repo.saveMeta(_chat, ChatMeta(keepOffline: false));
    await until(() => !away.keeps);
  });

  test("a chat over the limit is kept only where it says so", () async {
    away.keepByDefault = true;
    await home.start(keepOffline: null);
    await home.start(id: "small", keepOffline: null);
    await home.write("big.txt", "x" * (_Device.maxByDefault + 1));
    await connect();
    await until(
      () => away.hub.remotes.value.any((e) => e.chatId == "small" && e.kept),
    );
    expect(away.keeps, isFalse);

    await home.repo.saveMeta(_chat, ChatMeta(keepOffline: true));
    await until(() => away.keeps);
  });

  test("what both said apart is two branches on both", () async {
    await keptAndApart();
    await home.say("ours");
    await away.say("theirs");
    await connect(again: true);

    await until(() => !away.entry.local);
    final tree = ChatTree.of(await home.repo.readRecords(_chat));
    expect(tree.children["m2"], ["ours", "theirs"]);
    expect(await home.said(), ["m1", "m2", "ours"]);
    await until(
      () =>
          away.log.existsSync() &&
          away.log.readAsStringSync() == home.log.readAsStringSync(),
    );
  });

  test("a message deleted at home is deleted from the copy", () async {
    await keptAndApart();
    await home.repo.append(_chat, [const ChatRecord.rewind(messageId: "m2")]);
    await connect(again: true);
    await until(
      () => away.log.readAsStringSync() == home.log.readAsStringSync(),
    );
    await disconnect();
    expect(await away.said(), ["m1"]);
  });

  test("a message deleted from the copy is deleted at home", () async {
    await keptAndApart();
    await away.repo.append(_chat, [const ChatRecord.rewind(messageId: "m2")]);
    await connect(again: true);
    await until(() async => (await home.said()).length == 1);
    expect(await home.said(), ["m1"]);
  });

  test("a turn running at home is over before the copy is merged", () async {
    await keptAndApart();
    await away.say("theirs");
    home.turns.running = Completer();
    await connect(again: true);
    await until(() => home.turns.waited);
    expect(await home.said(), ["m1", "m2"]);
    expect(away.entry.local, isTrue);

    home.turns.finish();
    await until(() => !away.entry.local);
    expect(await home.said(), ["m1", "m2", "theirs"]);
  });

  test("a turn running on the copy is over before it is sent", () async {
    await keptAndApart();
    await away.say("theirs");
    away.turns.running = Completer();
    await connect(again: true);
    await until(() => away.turns.waited);
    await away.say("and more");
    expect(await home.said(), ["m1", "m2"]);

    away.turns.finish();
    await until(() => !away.entry.local);
    expect(await home.said(), ["m1", "m2", "theirs", "and more"]);
  });

  test("a name and settings given the copy are the chat's", () async {
    await keptAndApart();
    await away.repo.retitle(_chat, "Renamed");
    await away.repo.saveMeta(
      _chat,
      ChatMeta(keepOffline: true, memoryOff: true, writableDirs: ["/away"]),
    );
    await connect(again: true);
    await until(() => !away.entry.local);
    expect((await home.repo.loadState(_chat))!.title, "Renamed");
    final meta = await home.repo.loadMeta(_chat);
    expect(meta.memoryOff, isTrue);
    // What a chat may touch is each device's own.
    expect(meta.writableDirs, isEmpty);
  });

  test("a chat deleted from the copy is deleted at home", () async {
    await home.start();
    await connect();
    await until(() => away.keeps);
    // Followed, so the chat's settings are held here too.
    away.hub.followChat(_chat);
    final replica = SettingAddress.chat(SettingsOrigin.device(home.id), _chat);
    final data = away.hub.settingsSync.data!;
    await until(() => !data.document(replica).isEmpty);
    await disconnect();
    await away.repo.deleteChat(_chat);
    await until(() => away.hub.remotes.value.isEmpty);
    // Its settings go with it, though home has not heard yet.
    await until(() => data.document(replica).isEmpty);
    await connect(again: true);
    await until(() => !home.log.existsSync());
    await until(() => away.hub.remotes.value.isEmpty);
  });

  test("a deletion waits for the chat's own device to hear of it", () async {
    await keptAndApart();
    await away.repo.deleteChat(_chat);
    await until(() => away.hub.remotes.value.isEmpty);

    final other = await _Device.create(p.join(root.path, "other"));
    addTearDown(other.hub.dispose);
    await connect(to: other);
    // Heard of after the deletion, the chat being sent on the same connection.
    await other.repo.saveState(makeState("mark"));
    await until(() => away.hub.remotes.value.any((e) => e.chatId == "mark"));
    await other.start();
    await other.repo.deleteChat(_chat);
    await other.repo.saveState(makeState("after"));
    await until(() => away.hub.remotes.value.any((e) => e.chatId == "after"));

    await connect(again: true);
    await until(() => !home.log.existsSync());
  });

  test("a chat deleted at home is deleted here, whatever was added", () async {
    await keptAndApart();
    await away.say("theirs");
    await home.repo.deleteChat(_chat);
    await connect(again: true);
    await until(() => !away.log.existsSync());
    expect(away.hub.remotes.value, isEmpty);
    expect(await home.repo.listChats(), isEmpty);
  });

  test("a file changed on one side is changed on the other", () async {
    await home.start();
    await home.write("a.txt", "a");
    await home.write("b.txt", "b");
    await home.write("gone.txt", "gone");
    await connect();
    await until(() => away.keeps);
    await disconnect();

    await home.write("a.txt", "a at home");
    await away.write("b.txt", "b away");
    await File(p.join(away.workspace, "gone.txt")).delete();
    await connect(again: true);

    await until(() => away.read("a.txt") == "a at home");
    expect(home.read("b.txt"), "b away");
    expect(home.read("gone.txt"), isNull);
  });

  test("a file changed on both is kept both ways on both", () async {
    await home.start();
    await home.write("a.txt", "a");
    await connect();
    await until(() => away.keeps);
    await disconnect();

    await home.write("a.txt", "at home");
    await away.write("a.txt", "and away");
    await connect(again: true);

    final beside =
        "a (conflict ${ChatFiles.hashOf(utf8.encode("and away")).substring(0, 8)}).txt";
    await until(
      () => away.read("a.txt") == "at home" && away.read(beside) == "and away",
    );
    expect(home.read("a.txt"), "at home");
    expect(home.read(beside), "and away");
  });

  test("a file that cannot be read keeps no other from being kept", () async {
    await home.start();
    await home.write("locked.txt", "locked");
    await home.write("open.txt", "open");
    Process.runSync("chmod", ["000", p.join(home.workspace, "locked.txt")]);
    await connect();
    await until(() => away.keeps);
    expect(away.read("open.txt"), "open");
    expect(away.read("locked.txt"), isNull);
  });

  test("a file become a link here is not deleted at home", () async {
    await home.start();
    await home.write("a.txt", "a");
    await connect();
    await until(() => away.keeps);
    await disconnect();

    await File(p.join(away.workspace, "a.txt")).delete();
    await Link(p.join(away.workspace, "a.txt")).create(root.path);
    await away.say("theirs");
    await connect(again: true);
    await until(() => !away.entry.local);
    expect(home.read("a.txt"), "a");
  });

  test("a file home cannot write holds nothing else up", () async {
    await home.start();
    await home.write("real/a.txt", "a");
    await Link(p.join(home.workspace, "linked")).create(root.path);
    await connect();
    await until(() => away.keeps);
    await disconnect();

    await away.write("linked/mine.txt", "mine");
    await away.say("theirs");
    await connect(again: true);
    await until(() => !away.entry.local);
    expect(await home.said(), contains("theirs"));
    expect(away.read("linked/mine.txt"), "mine");
  });

  test("a chat this device has of its own is not kept", () async {
    await away.start(keepOffline: null);
    await away.say("my own");
    await home.start();
    await home.start(id: "other");
    await connect();
    await until(
      () => away.hub.remotes.value.any((e) => e.chatId == "other" && e.kept),
    );
    expect(away.keeps, isFalse);
    await away.hub.revoke(home.id);
    expect(await away.said(), ["m1", "m2", "my own"]);
  });

  test("a card moved here goes back to as it is at home", () async {
    await keptAndApart();
    final cards = File(p.join(p.dirname(away.log.path), "sm.json"));
    await cards.writeAsString("{}");
    await connect(again: true);
    await until(() => !cards.existsSync());
  });

  test("an anonymous chat is not kept until it is moved out", () async {
    await home.start(project: "anonymous");
    await home.start(id: "other");
    await connect();
    await until(() => away.hub.remotes.value.any((e) => e.kept));
    expect(away.keeps, isFalse);

    await home.repo.moveChat(_chat, null);
    await until(() => away.keeps);
  });

  test("what was said in a copy reaches home before the copy goes", () async {
    await keptAndApart();
    await away.say("theirs");
    await home.repo.moveChat(_chat, "anonymous");
    await connect(again: true);
    await until(() async => (await home.said()).contains("theirs"));
    await until(() => !away.keeps);
  });

  test("a file home cannot write keeps a copy that was to go", () async {
    await keptAndApart();
    await away.write("plan.txt", "theirs");
    // Where the file would go at home is a directory.
    await Directory(p.join(home.workspace, "plan.txt")).create(recursive: true);
    await away.say("m3");
    await home.repo.saveMeta(_chat, ChatMeta(keepOffline: false));
    await connect(again: true);
    await until(() async => (await home.said()).contains("m3"));
    // Answered after the copy's, so the copy's has been by then.
    await home.start(id: "next");
    await until(
      () => away.hub.remotes.value.any((e) => e.chatId == "next" && e.kept),
    );
    expect(away.read("plan.txt"), "theirs");
    expect(away.entry.local, isFalse);
  });

  test("a file home could not write outlives its chat's move", () async {
    await keptAndApart();
    await away.write("plan.txt", "theirs");
    await Directory(p.join(home.workspace, "plan.txt")).create(recursive: true);
    await connect(again: true);
    await away.say("m3");
    await until(() async => (await home.said()).contains("m3"));

    await home.repo.createProject("other");
    await home.repo.moveChat(_chat, "other");
    await home.start(id: "next");
    await until(
      () => away.hub.remotes.value.any((e) => e.chatId == "next" && e.kept),
    );
    expect(away.read("plan.txt"), "theirs");
  });

  test("what a copy is given with its device there reaches it", () async {
    await home.start();
    await connect();
    await until(() => away.keeps && !away.entry.local);
    await away.say("m3");
    await until(() async => (await home.said()).contains("m3"));
    await until(() => !away.entry.local);
  });

  test("only what is new of a log is sent", () async {
    await home.start();
    await home.say("m3");
    final link = _Link();
    final serving = OfflineHome(
      home.repo,
      ChatFiles(home.config),
      link,
      maxByDefault: _Device.maxByDefault,
    );
    final log = await home.repo.readRecords(_chat);
    await serving.serve(
      "phone",
      SyncCopyRequest(
        requestId: "q",
        chatId: _chat,
        fromLine: 2,
        sharedHash: ChatFiles.hashOfLog(log.take(2)),
      ),
    );
    final answer = link.sent.single as SyncCopyIndex;
    expect(answer.records, log.skip(2));
    expect(answer.files.keys, isNot(contains(endsWith("conv.jsonl"))));
  });

  test("a log rewritten at home is taken whole", () async {
    await keptAndApart();
    await away.say("theirs");
    final lines = await home.log.readAsLines();
    await home.log.writeAsString("${lines.skip(1).join("\n")}\n");
    await connect(again: true);
    await until(() async => (await home.said()).contains("theirs"));
    await until(
      () => away.log.readAsStringSync() == home.log.readAsStringSync(),
    );
  });

  test("a kept chat is followed from its copy, not from nothing", () async {
    await home.start();
    for (var i = 0; i < 100; i++) {
      await home.say("long-$i-${"x" * 2000}");
    }
    await connect();
    await until(() => away.keeps);
    await disconnect();
    var sent = 0;
    await connect(again: true, sends: (bytes) => sent += bytes);
    away.hub.followChat(_chat);
    await until(
      () =>
          away.hub.mirror(_chat)?.records.length == 102 &&
          away.hub.mirrorLoads.value.isEmpty,
    );
    // The log is over 200KB, and none of it crossed again.
    expect(sent, lessThan(16 * 1024));
  });

  test("a log rewritten at home while away reaches a mirror whole", () async {
    await home.start(keepOffline: false);
    await connect();
    away.hub.followChat(_chat);
    await until(() => away.hub.mirror(_chat)?.records.length == 2);
    await disconnect();

    final lines = await home.log.readAsLines();
    await home.log.writeAsString("${lines.skip(1).join("\n")}\n");
    await home.say("m3");
    await connect(again: true);

    final log = await home.repo.readRecords(_chat);
    await until(() => listEquals(away.hub.mirror(_chat)?.records, log));
  });

  test("an edit before a mirror's last record reaches it too", () async {
    await home.start(keepOffline: false);
    await connect();
    away.hub.followChat(_chat);
    await until(() => away.hub.mirror(_chat)?.records.length == 2);
    await disconnect();

    // Its last record, m2, is still the second line.
    final lines = await home.log.readAsLines();
    await home.log.writeAsString(
      "${[lines.first.replaceFirst('"m1"', '"m0"'), ...lines.skip(1)].join("\n")}\n",
    );
    await home.say("m3");
    await connect(again: true);

    final log = await home.repo.readRecords(_chat);
    await until(() => listEquals(away.hub.mirror(_chat)?.records, log));
  });

  /// A chat in a project of [home]'s that [away] has a copy of.
  Future<void> keptInProject(ProjectSettings settings) async {
    await home.repo.createProject("work");
    await home.repo.saveProjectSettings("work", settings);
    await home.start(project: "work");
    await connect();
    await until(() => away.keeps);
  }

  ProjectSettings kept() =>
      away.repo.projectSettings(OfflineProject(home.id, "work").name);

  test("a copy runs under its project's settings, less the grants", () async {
    await keptInProject(
      ProjectSettings(
        omada: true,
        turnMaxSteps: 40,
        writableDirs: ["/srv"],
        environment: {"TOKEN": "secret"},
      ),
    );
    expect(await away.repo.projectOf(_chat), "work", reason: "its mirror's");
    await disconnect();
    expect(
      await away.repo.projectOf(_chat),
      OfflineProject(home.id, "work").name,
    );
    expect(kept().omada, isTrue);
    expect(kept().turnMaxSteps, 40);
    expect(kept().writableDirs, isEmpty);
    expect(kept().environment, isNull);
  });

  test("a copy has its project's instructions, as they are at home", () async {
    final instructions = away.config.projectInstructionsFile(
      project: OfflineProject(home.id, "work").name,
    );
    await home.repo.createProject("work");
    await home.repo.saveProjectInstructions("work", "Be terse.");
    await keptInProject(ProjectSettings());
    expect(File(instructions).readAsStringSync(), "Be terse.");
    await disconnect();

    // Changed here they stay here, and only until home is back.
    await File(instructions).writeAsString("Be verbose.");
    await home.repo.saveProjectInstructions("work", "Be kind.");
    await connect(again: true);
    await until(() => File(instructions).readAsStringSync() == "Be kind.");
    expect(await home.repo.projectInstructions("work"), "Be kind.");
    await disconnect();

    await home.repo.saveProjectInstructions("work", "");
    await connect(again: true);
    await until(() => !File(instructions).existsSync());
  });

  test("a project's settings changed at home reach the copy", () async {
    await keptInProject(ProjectSettings(omada: true));
    await home.repo.saveProjectSettings(
      "work",
      home.repo.projectSettings("work")..omada = false,
    );
    await until(() => !kept().omada);
  });

  test("a project's settings changed on both sides are joined", () async {
    await keptInProject(ProjectSettings());
    await disconnect();
    final at = (device: home.id, project: "work");
    final there = kept();
    expect(
      await away.hub.writeRemoteProject(at, there..turnMaxSteps = 60),
      isNull,
    );
    await home.repo.saveProjectSettings(
      "work",
      home.repo.projectSettings("work")..omada = true,
    );
    await connect(again: true);
    await until(() => home.repo.projectSettings("work").turnMaxSteps == 60);
    await until(() => kept().omada);
    expect(home.repo.projectSettings("work").omada, isTrue);
    expect(kept().turnMaxSteps, 60);
  });

  test("a draft read before another change does not undo it", () async {
    await keptInProject(ProjectSettings());
    await disconnect();
    final at = (device: home.id, project: "work");
    final draft = kept();
    expect(
      await away.hub.writeRemoteProject(at, kept().copy()..turnMaxSteps = 60),
      isNull,
    );
    expect(
      await away.hub.writeRemoteProject(at, draft.copy()..omada = true),
      isNull,
    );
    expect(kept().turnMaxSteps, 60);
    expect(kept().omada, isTrue);
  });

  test("two projects of a device keep their settings apart", () async {
    await home.repo.createProject("other");
    await home.repo.saveProjectSettings(
      "other",
      ProjectSettings(turnMaxSteps: 20),
    );
    await home.start(id: "there", project: "other");
    await keptInProject(ProjectSettings(turnMaxSteps: 40));
    await until(() => away.hub.remotes.value.where((e) => e.kept).length == 2);
    expect(kept().turnMaxSteps, 40);
    expect(
      away.repo
          .projectSettings(OfflineProject(home.id, "other").name)
          .turnMaxSteps,
      20,
    );
  });

  test("a chat moved to another project is kept there", () async {
    await keptInProject(ProjectSettings());
    await home.repo.createProject("other");
    await home.repo.moveChat(_chat, "other");
    final there = File(
      away.config.convFile(
        _chat,
        project: OfflineProject(home.id, "other").name,
      ),
    );
    await until(() => away.keeps && there.existsSync());
    await disconnect();
    expect(await away.said(), ["m1", "m2"]);
  });

  test("the later of two changes to a setting is kept", () async {
    await keptAndApart();
    Future<void> set(_Device device, int hour, ReasoningEffort effort) async {
      final meta = await device.repo.loadMeta(_chat);
      withClock(
        Clock.fixed(DateTime.utc(2026, 1, 1, hour)),
        () => meta.reasoningEffort = effort,
      );
      await device.repo.saveMeta(_chat, meta);
    }

    await set(away, 1, ReasoningEffort.low);
    await set(home, 2, ReasoningEffort.high);
    await connect(again: true);
    // The file, since online the copy's are read from its mirror.
    await until(
      () =>
          ChatMeta.fromJson(
            jsonDecode(away.meta.readAsStringSync()) as Map<String, dynamic>,
          ).reasoningEffort ==
          ReasoningEffort.high,
    );
    final meta = await home.repo.loadMeta(_chat);
    expect(meta.reasoningEffort, ReasoningEffort.high);
  });

  test("version control's directories stay where they are", () async {
    await home.start();
    await home.write("repo/.git/HEAD", "ref");
    await home.write("repo/.svn/entries", "1");
    await home.write("repo/main.c", "int main;");
    await connect();
    await until(() => away.keeps);
    expect(away.read("repo/main.c"), "int main;");
    expect(away.read("repo/.git/HEAD"), isNull);
    expect(away.read("repo/.svn/entries"), isNull);
  });

  test("a copy is there after a restart, with its device away", () async {
    await keptAndApart();
    final again = await _Device.create(p.join(root.path, "away"));
    addTearDown(again.hub.dispose);
    expect(again.entry.local, isTrue);
    expect(await again.said(), ["m1", "m2"]);
    // It is no chat of this device's.
    expect(await again.repo.listChats(), isEmpty);
    expect(await again.repo.listProjects(), isEmpty);
  });

  test("unpairing deletes the copies", () async {
    await keptAndApart();
    await away.hub.revoke(home.id);
    expect(Directory(away.config.offlineDir).listSync(), isEmpty);
    expect(away.hub.remotes.value, isEmpty);
  });
}

const _chat = "chat-1";

Future<void> until(FutureOr<bool> Function() done) =>
    waitFor(done, limit: const Duration(seconds: 10));

/// The way to a peer, keeping what went.
class _Link extends Fake implements OfflineLink {
  final sent = <SyncMessage>[];

  @override
  bool isBusy(String chatId) => false;

  @override
  Future<void> send(String peerId, SyncMessage message) async =>
      sent.add(message);
}

/// A device's running turns, as the app's driver answers for them.
class _Turns extends Fake implements RemoteTurns {
  _Turns(this._repo);

  final ChatRepository _repo;
  Completer<void>? running;
  bool waited = false;

  void finish() {
    running!.complete();
    running = null;
  }

  @override
  bool isBusy(String chatId) => running != null;

  @override
  Future<void> idle(String chatId) {
    waited = true;
    return running!.future;
  }

  @override
  Future<void> reload(String chatId) async {}

  @override
  AppSettings get appSettings => AppSettings();

  @override
  Future<void> writeProject(String? project, ProjectSettings settings) =>
      _repo.saveProjectSettings(project, settings);

  @override
  Future<void> delete(String chatId) => _repo.deleteChat(chatId);

  @override
  Future<void> saveState(
    String chatId,
    ChatState state, {
    required bool reanchor,
  }) => _repo.saveState(state, reanchor: reanchor);
}

class _Device {
  _Device._(this.config, this.hub, this.repo, this.turns);

  /// Far over what the conversation alone comes to.
  static const maxByDefault = 64 * 1024;

  final _Turns turns;

  static Future<_Device> create(String dir) async {
    final config = await AppConfig.load(const LocalFileSystem(), dir);
    final hub = await testSyncHub(devices: FakeDeviceRegistry());
    final data = AppData(config, deviceId: hub.identity.id, remoteWriter: hub);
    hub.settingsSync.data = data;
    final repo = ChatRepository(FileChatStore(config), FakeBackend(), data);
    final turns = _Turns(repo);
    hub.remoteTurns = turns;
    final device = _Device._(config, hub, repo, turns);
    hub.attach(
      repo,
      offline: OfflineStorage(
        files: ChatFiles(config),
        ledger: OfflineCopyLedger(config),
        byDefault: () => device.keepByDefault,
        maxByDefault: maxByDefault,
      ),
    );
    await hub.loadCopies();
    return device;
  }

  final AppConfig config;
  final SyncHub hub;
  final ChatRepository repo;
  bool keepByDefault = false;

  String get id => hub.identity.id;

  RemoteChatEntry get entry =>
      hub.remotes.value.singleWhere((e) => e.chatId == _chat);

  bool get keeps => hub.remotes.value.any((e) => e.chatId == _chat && e.kept);

  /// The directory [_chat] is in, as this device's own or as a copy.
  String get _project {
    final offline = Directory(config.offlineDir);
    if (!offline.existsSync()) return config.projectDir();
    final device = offline.listSync().first.path;
    return Directory(p.join(device, "projects")).listSync().first.path;
  }

  File get meta => File(p.join(_project, "chats", _chat, "meta.json"));

  File get log => File(p.join(_project, "chats", _chat, "conv.jsonl"));

  String get workspace => p.join(_project, "workspace", "chats", _chat);

  Future<void> start({
    String id = _chat,
    String? project,
    bool? keepOffline = true,
  }) async {
    // Any other is the older, so listed and asked for after it.
    final now = DateTime.utc(id == _chat ? 2026 : 2025);
    await repo.saveState(
      ChatState(
        id: id,
        title: "Chat",
        project: project,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.saveMeta(id, ChatMeta(keepOffline: keepOffline));
    await say("m1", id: id);
    await say("m2", id: id);
  }

  Future<void> say(String message, {String id = _chat}) => repo.append(id, [
    ChatRecord.message(
      id: message,
      role: MessageRole.user,
      createdAt: DateTime.utc(2026),
    ),
  ]);

  Future<List<String>> said() async => [
    for (final m in (await repo.openChat(_chat)).messages) m.id,
  ];

  Future<void> write(String path, String text) async {
    final file = File(p.join(workspace, path));
    await file.create(recursive: true);
    await file.writeAsString(text);
  }

  String? read(String path) {
    final file = File(p.join(workspace, path));
    return file.existsSync() ? file.readAsStringSync() : null;
  }
}
