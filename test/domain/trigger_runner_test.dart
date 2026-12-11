import "dart:io";

import "package:file/local.dart";
import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart" show Chat, ChatState;
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/model/trigger_runner.dart";
import "package:entoli_core/model/turn_sender.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";

import "../fakes.dart";

void main() {
  late Directory tmp;
  late AppConfig config;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("trigger_runner_test_");
    config = AppConfig.forDirectory(const LocalFileSystem(), tmp.path);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  ChatRepository repo() => ChatRepository(
    FileChatStore(config),
    FakeBackend(),
    () => AppSettings(defaultProviderId: "anthropic", defaultModelId: "claude"),
    config,
  );

  /// The runner with its two callbacks and the fake driver captured, so a test
  /// can assert what it stamped, when it told the sidebar, and what it drove.
  (TriggerRunner, List<Trigger>, List<String>, FakeTurnSender) runner(
    ChatRepository repository, {
    ReminderAlarms? alarms,
  }) {
    final stamped = <Trigger>[];
    final listed = <String>[];
    final driver = FakeTurnSender();
    return (
      TriggerRunner(
        repo: repository,
        sender: driver,
        alarms: alarms ?? const UnavailableReminderAlarms(),
        onListChanged: listed.add,
        tr: () => AppLanguage.english.translations,
        onTriggerFired: (t) async => stamped.add(t),
      ),
      stamped,
      listed,
      driver,
    );
  }

  Trigger trigger({String? chatId, TriggerSource? source, String? member}) =>
      Trigger(
        id: "r1",
        name: "Morning sweep",
        prompt: "Check the builds",
        source: source ?? ScheduleSource(at: DateTime(2026, 8, 22, 9)),
        chatId: chatId,
        member: member,
      );

  test("runs the prompt in a new chat in the trigger's project", () async {
    final repository = repo();
    final (run, _, listed, driver) = runner(repository);
    final result = await run.run(trigger(), "", const []);

    final chat = await repository.openChat(result.chatId);
    expect(chat.state.title, "Morning sweep");
    expect(chat.state.project, isNull);
    expect(listed, [result.chatId]);
    expect(driver.calls.single.chatId, result.chatId);
    // No fire reason, no added line: the user set this prompt, and it sends
    // as written.
    expect(driver.calls.single.prompt, "Check the builds");
    expect(result.outcome, TurnOutcome.done);
  });

  test(
    "a trigger in a paired device's chat is switched off, unfired",
    () async {
      final repository = repo();
      final chat = await repository.createChat();
      await repository.saveState(chat.state);
      final (run, stamped, _, driver) = runner(repository);
      repository.remote = _Mirrored(chat);
      final result = await run.run(
        trigger(chatId: chat.state.id),
        "",
        const [],
      );
      expect(result.targetGone, isTrue);
      expect(stamped, isEmpty);
      expect(driver.calls, isEmpty);
    },
  );

  test("a named project is resolved against the ones that exist", () async {
    final repository = repo();
    await repository.createProject("work");
    final (run, _, _, _) = runner(repository);
    final result = await run.run(
      Trigger(
        id: "r1",
        name: "n",
        prompt: "p",
        source: ScheduleSource(at: DateTime(2026, 8, 22, 9)),
        project: "work",
      ),
      "",
      const ["work"],
    );

    final chat = await repository.openChat(result.chatId);
    expect(chat.state.project, "work");
  });

  test(
    "writes meta.json with headless, approveMode never, and the TTL",
    () async {
      final repository = repo();
      final (run, _, _, _) = runner(repository);
      final result = await run.run(
        Trigger(
          id: "r1",
          name: "n",
          prompt: "p",
          source: ScheduleSource(at: DateTime(2026, 8, 22, 9)),
          tempChatTtl: TempChatTtl.off,
        ),
        "",
        const [],
      );

      final meta = ChatMeta.parse(
        File(config.metaFile(result.chatId)).readAsStringSync(),
      );
      expect(meta.approveMode, ApproveMode.never);
      expect(meta.headless, true);
      expect(meta.tempChatTtl, TempChatTtl.off);
      expect(File(config.stateFile(result.chatId)).existsSync(), isTrue);
    },
  );

  test("no TTL of its own leaves the chat's to inherit", () async {
    final repository = repo();
    final (run, _, _, _) = runner(repository);
    final result = await run.run(trigger(), "", const []);

    final meta = ChatMeta.parse(
      File(config.metaFile(result.chatId)).readAsStringSync(),
    );
    expect(meta.tempChatTtl, isNull);
  });

  test("stamps fired, at the clock's time, before the turn runs", () async {
    final repository = repo();
    final driver = FakeTurnSender();
    final firedAt = DateTime(2026, 8, 22, 9, 0, 3);
    final turnsAtStamp = <int>[];

    final run = TriggerRunner(
      repo: repository,
      sender: driver,
      alarms: const UnavailableReminderAlarms(),
      onListChanged: (_) {},
      tr: () => AppLanguage.english.translations,
      onTriggerFired: (t) async {
        expect(t.lastFiredAt, firedAt);
        turnsAtStamp.add(driver.calls.length);
      },
      clock: Clock.fixed(firedAt),
    );
    await run.run(trigger(), "", const []);

    // The stamp is in place before the turn starts — a crash mid-turn must
    // not re-run the prompt.
    expect(turnsAtStamp, [0]);
    expect(driver.calls, hasLength(1));
  });

  test("returns the driver's outcome and snippet", () async {
    final repository = repo();
    final (run, _, _, driver) = runner(repository);
    driver.outcome = TurnOutcome.error;
    driver.snippet = "partial reply";
    final result = await run.run(trigger(), "", const []);

    expect(result.outcome, TurnOutcome.error);
    expect(result.snippet, "partial reply");
  });

  group("a trigger pointed at its own chat", () {
    test("sends into the chat rather than making one, not headless", () async {
      final repository = repo();
      final chat = await repository.createChat(title: "workshop");
      final (run, stamped, listed, driver) = runner(repository);
      final result = await run.run(
        trigger(chatId: chat.state.id),
        "",
        const [],
      );

      expect(result.chatId, chat.state.id);
      expect(driver.calls.single.chatId, chat.state.id);
      // Not headless there: the created-chat flow wrote the trigger's meta;
      // the existing chat keeps its own, and a trigger turn has an ask_user
      // owner.
      final meta = await repository.loadMeta(chat.state.id);
      expect(meta.approveMode, isNot(ApproveMode.never));
      // No sidebar entry to make: the chat exists already.
      expect(listed, isEmpty);
      // The stamp still came first.
      expect(stamped.single.lastFiredAt, isNotNull);
    });

    test("words the reason into the prompt", () async {
      final repository = repo();
      final chat = await repository.createChat(title: "workshop");
      final (run, _, _, driver) = runner(repository);
      await run.run(
        trigger(chatId: chat.state.id),
        "file build.log changed",
        const [],
      );

      expect(
        driver.calls.single.prompt,
        "Check the builds\n\n(file build.log changed)",
      );
    });

    test(
      "a chat that has been deleted answers gone and runs nothing",
      () async {
        final repository = repo();
        final chat = await repository.createChat(title: "brief");
        final chatId = chat.state.id;
        await repository.deleteChat(chatId);
        final alarms = FakeReminderAlarms();
        final (run, stamped, _, driver) = runner(repository, alarms: alarms);
        final result = await run.run(trigger(chatId: chatId), "", const []);

        // No turn ran, and the notification is worded — the manager owns the
        // disarm itself (targetGone), from the fire's own copy.
        expect(driver.calls, isEmpty);
        expect(result.targetGone, isTrue);
        expect(result.outcome, TurnOutcome.error);
        expect(alarms.posted.single.body, contains("no longer exists"));
        // No stamp mid-run: nothing fired, lastFiredAt is the manager's to
        // decide with.
        expect(stamped, isEmpty);
      },
    );
  });

  group("a trigger naming a member", () {
    test("the chatless fire puts the mention ahead of the prompt", () async {
      final (run, _, _, driver) = runner(repo());
      await run.run(trigger(member: "researcher"), "", const []);

      // Sigil included, on the head of the text: the composer resolves it
      // into the message and the room routes it like any message sent.
      expect(driver.calls.single.prompt, "@researcher\n\nCheck the builds");
    });

    test("the same-chat fire is worded the one way", () async {
      final repository = repo();
      final chat = await repository.createChat(title: "room");
      final (run, _, _, driver) = runner(repository);
      await run.run(
        trigger(chatId: chat.state.id, member: "researcher"),
        "schedule: 9:00",
        const [],
      );

      // Both targets one path — the mention, the prompt, the reason.
      expect(driver.calls.single.chatId, chat.state.id);
      expect(
        driver.calls.single.prompt,
        "@researcher\n\nCheck the builds\n\n(schedule: 9:00)",
      );
    });
  });
}

/// [chat], as a paired device's.
class _Mirrored extends Fake implements RemoteChats {
  _Mirrored(this.chat);

  final Chat chat;

  @override
  Chat chatOf(String chatId) => chat;

  @override
  ChatState stateOf(String chatId) => chat.state;
}
