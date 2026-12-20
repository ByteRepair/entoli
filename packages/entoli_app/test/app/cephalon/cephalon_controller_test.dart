import "dart:async";

import "package:entoli_app/app/cephalon/cephalon_errors.dart";
import "package:entoli_app/app/cephalon/cephalon_seat.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_app/providers.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/settings/keys.dart";
import "package:flutter_test/flutter_test.dart";

import "../../cephalon_fakes.dart";
import "../../data/builtin/builtin_fakes.dart" show FakeLlmClient;
import "../../harness.dart";

void main() {
  late FakeDesktopHost host;
  late FakeCephalonWindow window;
  late FakeHotkey hotkey;
  late FakeCephalonDriver driver;
  late TestApp app;

  setUp(() {
    host = FakeDesktopHost();
    window = FakeCephalonWindow();
    hotkey = FakeHotkey();
    driver = FakeCephalonDriver();
    app = TestApp.create(
      cephalon: fakeCephalon(host, window, hotkey),
      cephalonDrivers: FakeCephalonDrivers(driver),
    );
  });
  tearDown(() => app.dispose());

  CephalonSeat seat() => app.container.read(cephalonSeatProvider.notifier);
  SeatedCephalon? seated() => app.container.read(cephalonSeatProvider);
  CephalonController session() => seated()!.session;
  CephalonViewState state() => seated()!.state;

  /// Live video picked, with Google's live model watching the desktop.
  Future<void> pickLive() async {
    final config = GoogleProvider.preset.copyWith(id: "google");
    final google = WatchingGoogle(config);
    final settings = AppSettings(llmProviders: [config])
      ..cephalonStyle = CephalonStyle.live;
    settings.doc
      ..set(SettingKeys.cephalonVideoProviderId, "google")
      ..set(SettingKeys.cephalonVideoModelId, google.liveModel);
    await app.seedSettings(settings);
    app.backend.providers = () => [google];
  }

  /// Cephalon on over a chat that exists and has loaded.
  Future<String> startOverChat() async {
    await pickLive();
    final chat = await app.seedChat();
    final id = chat.state.id;
    await waitFor(
      () => app.container.read(chatControllerProvider(id)).chat != null,
      what: "the chat to load",
    );
    await seat().open(id);
    return id;
  }

  List<Message> messages(String id) =>
      app.container.read(chatControllerProvider(id)).chat?.messages ?? const [];

  group("starting", () {
    test("enters the bar, holds the shortcut and opens the driver", () async {
      await startOverChat();

      expect(state().status, CephalonStatus.watching);
      expect(window.inBar, isTrue);
      expect(window.height, cephalonBarHeight);
      expect(hotkey.registered, "ctrl+alt+space");
      expect(driver.instructions, isNotNull);
    });

    test("says it is not set up, with no model picked", () async {
      await seat().open(null);

      expect(state().status, CephalonStatus.failed);
      expect(state().error, "Cephalon is not set up");
      expect(window.inBar, isFalse);
    });

    test("a Stop while the bar comes up leaves no bar", () async {
      final hold = window.hold = Completer<void>();
      await pickLive();
      final opening = seat().open(null);
      await pumpEventQueue();
      seat().close();
      hold.complete();
      await opening;
      await pumpEventQueue();

      expect(window.inBar, isFalse);
      expect(hotkey.registered, isNull);
    });

    test("a Stop while the shortcut is taken leaves no shortcut", () async {
      final hold = hotkey.hold = Completer<void>();
      await pickLive();
      final opening = seat().open(null);
      await pumpEventQueue();
      seat().close();
      hold.complete();
      await opening;
      await pumpEventQueue();

      expect(hotkey.registered, isNull);
      expect(window.inBar, isFalse);
      expect(driver.instructions, isNull);
    });

    test("tells the driver the conversation, capped at its end", () async {
      await pickLive();
      final made = await app.repo.createChat();
      await app.writeChat(
        made.copyWith(
          messages: [
            for (var i = 0; i < 20; i++)
              Message(
                id: "m$i",
                role: i.isEven ? MessageRole.user : MessageRole.assistant,
                createdAt: DateTime(2026),
                parts: [MessagePart.text(text: "$i ${"word " * 200}")],
              ),
          ],
        ),
      );
      final id = made.state.id;
      await waitFor(() => messages(id).length == 20, what: "the chat to load");
      await seat().open(id);

      final told = driver.instructions!;
      expect(told, startsWith("The conversation so far:\n"));
      expect(told, contains("Assistant: 19 word"));
      expect(told, isNot(contains("User: 0 word")));
      expect(told.length, lessThan(4100));
    });

    test("runs on with a shortcut another app holds", () async {
      hotkey.refuse = const DesktopFailure("taken");
      await startOverChat();

      expect(state().status, CephalonStatus.watching);
      expect(hotkey.registered, isNull);
    });

    test("takes no input or microphone until the driver is open", () async {
      await pickLive();
      final hold = window.hold = Completer<void>();
      final opening = seat().open(null);
      await pumpEventQueue();
      expect(state().status, CephalonStatus.starting);

      await session().tell("open the mail");
      await session().toggleListening();
      expect(driver.told, isEmpty);
      expect(driver.microphone, isFalse);

      hold.complete();
      await opening;
      expect(state().status, CephalonStatus.watching);
      await session().tell("open the mail");
      expect(driver.told, ["open the mail"]);
    });
  });

  group("a host failure", () {
    for (final (code, words) in [
      (
        "denied",
        "The system refused. Grant Cephalon's permissions in "
            "Settings > Cephalon.",
      ),
      (
        "ownWindow",
        "That would click on Entoli's own window, which Cephalon never "
            "touches.",
      ),
      ("noWindow", "Entoli's window is not open."),
      (
        "capture",
        "The screen could not be captured. Check Screen recording in "
            "Settings > Cephalon.",
      ),
    ]) {
      test("$code is said in words the user can act on", () async {
        window.refuse = DesktopFailure(code);
        await startOverChat();

        expect(state().status, CephalonStatus.failed);
        expect(state().error, words);
        expect(window.inBar, isFalse);
        expect(hotkey.registered, isNull);
      });
    }

    test("a failure once it runs is said in the same words", () async {
      await startOverChat();
      driver.said.add(const CephalonEnded(DesktopFailure("capture")));
      await waitFor(
        () => state().status == CephalonStatus.failed,
        what: "the failure",
      );

      expect(
        state().error,
        "The screen could not be captured. Check Screen recording in "
        "Settings > Cephalon.",
      );
    });

    test("any other code reads as the native half's message", () {
      final tr = app.container.read(translationProvider);
      expect(
        cephalonFailure(
          const DesktopFailure("invalid", "No such key: fn"),
        )?.said(tr),
        "No such key: fn",
      );
    });

    test("taken and hotkey are the shortcut's", () {
      final tr = app.container.read(translationProvider);
      expect(
        cephalonFailure(const DesktopFailure("taken"))?.said(tr),
        "Another app already uses this shortcut. Pick another.",
      );
      expect(
        cephalonFailure(const DesktopFailure("hotkey"))?.said(tr),
        "The system did not accept this shortcut.",
      );
    });
  });

  test("what is typed reaches the driver", () async {
    await startOverChat();
    await session().tell("  open the mail  ");

    expect(driver.told, ["open the mail"]);
    expect(state().status, CephalonStatus.acting);
  });

  test("nothing typed reaches nothing", () async {
    await startOverChat();
    await session().tell("   ");

    expect(driver.told, isEmpty);
  });

  test("an answer lands in the chat with what was asked", () async {
    final id = await startOverChat();
    await session().tell("open the mail");
    driver.said
      ..add(const CephalonActed("click Mail", "done"))
      ..add(const CephalonFinished("Mail is open."));
    await waitFor(() => messages(id).length >= 2, what: "the exchange");

    final text = messages(id).map((m) => m.plainText).join("\n");
    expect(text, contains("open the mail"));
    expect(text, contains("Mail is open."));
    expect(state().status, CephalonStatus.watching);
    expect(messages(id).first.spoken, isNull);
    expect(messages(id).first.voiceContext, isNull);
  });

  test("a driver stopped at its step limit says so in the chat", () async {
    final id = await startOverChat();
    await session().tell("open the mail");
    driver.said.add(const CephalonGaveUp(50));
    await waitFor(() => messages(id).length >= 2, what: "the exchange");

    final text = messages(id).map((m) => m.plainText).join("\n");
    expect(text, contains("Stopped after 50 steps"));
    expect(state().status, CephalonStatus.watching);
  });

  test("the first words make the chat a new session writes into", () async {
    await pickLive();
    await seat().open(null);
    expect(state().chatId, isNull);

    await session().tell("open the mail");

    expect(state().chatId, isNotNull);
    expect(driver.told, ["open the mail"]);
  });

  test("a hand-off is sent into the chat, and its end told back", () async {
    final id = await startOverChat();
    driver.said.add(const CephalonHandedOff("Summarise this page"));
    await waitFor(
      () => messages(id).any(
        (m) =>
            m.role == MessageRole.user && m.plainText == "Summarise this page",
      ),
      what: "the hand-off",
    );
    await waitFor(() => driver.reported.isNotEmpty, what: "the report");
    expect(driver.told, isEmpty);

    expect(seated(), isNotNull);
  });

  test("a hand-off after the driver spoke and acted says the user's words "
      "once", () async {
    final id = await startOverChat();
    await session().tell("find my notes");
    driver.said
      ..add(const CephalonSaid("Let me look."))
      ..add(const CephalonActed("click", "done"))
      ..add(const CephalonHandedOff("find my notes"));
    await waitFor(() => driver.reported.isNotEmpty, what: "the report");
    driver.said.add(const CephalonFinished("Found them."));
    await waitFor(
      () => messages(id).lastOrNull?.plainText.contains("Found them.") ?? false,
      what: "the answer",
    );

    final asked = messages(id).where((m) => m.role == MessageRole.user);
    expect(asked.map((m) => m.plainText), ["find my notes"]);
    expect(messages(id).last.plainText, contains("Let me look."));
  });

  test("what a driver hears lands with its answer, when it rests", () async {
    final id = await startOverChat();
    driver.said
      ..add(const CephalonHeard("open the mail"))
      ..add(const CephalonActed("click", "done"))
      ..add(const CephalonSaid("Mail is open."))
      ..add(const CephalonIdle());
    await waitFor(() => messages(id).length >= 2, what: "the exchange");

    final [asked, answer] = messages(id);
    expect(asked.role, MessageRole.user);
    expect(asked.plainText, "open the mail");
    expect(answer.plainText, startsWith("Mail is open."));
    expect(state().status, CephalonStatus.watching);
  });

  test("an answer after a hand-off lands on its own, before the next "
      "ask", () async {
    final id = await startOverChat();
    await session().tell("first");
    driver.said.add(const CephalonHandedOff("first"));
    await waitFor(() => driver.reported.isNotEmpty, what: "the report");
    driver.said.add(const CephalonFinished("Answer one."));
    await waitFor(
      () => messages(id).lastOrNull?.plainText == "Answer one.",
      what: "the first answer",
    );
    await session().tell("second");
    driver.said.add(const CephalonFinished("Answer two."));
    await waitFor(
      () => messages(id).lastOrNull?.plainText == "Answer two.",
      what: "the second answer",
    );

    expect(messages(id).map((m) => m.plainText).toList().reversed.take(3), [
      "Answer two.",
      "second",
      "Answer one.",
    ]);
  });

  group("listening", () {
    test("says why it did not begin, and goes on", () async {
      driver.hears = false;
      await startOverChat();
      await session().toggleListening();

      expect(state().listening, isFalse);
      expect(state().listenError, isNotEmpty);
      expect(state().status, CephalonStatus.watching);
    });

    test("opens the driver's own microphone, and Mute closes it", () async {
      await startOverChat();

      await session().toggleListening();
      expect(driver.microphone, isTrue);
      expect(state().listening, isTrue);

      await session().toggleListening();
      expect(driver.microphone, isFalse);
      expect(state().listening, isFalse);
    });
  });

  group("approvals", () {
    test("ask by default, and the real pointer waits on the user", () async {
      await startOverChat();
      expect(driver.approveMode(), ApproveMode.ask);

      final asked = driver.approve(
        const CephalonRequest("click 10,20", realPointer: true),
      );
      await pumpEventQueue();

      expect(state().status, CephalonStatus.approving);
      expect(state().request?.realPointer, isTrue);
      expect(window.focused, greaterThan(0));

      session().answer(true);
      expect(await asked, isTrue);
      expect(state().status, CephalonStatus.acting);
      expect(state().request, isNull);
    });

    test("the classifier lets an action run, and leaves the rest to the "
        "user", () async {
      await startOverChat();
      final judge = FakeLlmClient([
        [
          const LlmCompletion(
            message: LlmMessage(role: LlmRole.assistant, text: "allow"),
          ),
        ],
        [
          const LlmCompletion(
            message: LlmMessage(role: LlmRole.assistant, text: "deny"),
          ),
        ],
      ]);
      app.backend.providers = () => [JudgingGoogle(judge)];
      await app.container
          .read(appSettingsProvider.notifier)
          .edit(
            (s) => s
              ..classifierProviderId = "google"
              ..classifierModelId = "judge",
          );
      await session().tell("open the mail");
      const request = CephalonRequest(
        "click",
        realPointer: false,
        on: 'button "Inbox" in Mail',
      );

      expect(await driver.approve(request), isTrue);
      expect(state().status, isNot(CephalonStatus.approving));
      expect(judge.sent.single.last.text, contains("open the mail"));
      expect(judge.sent.single.last.text, contains("Inbox"));

      final asked = driver.approve(request);
      await waitFor(
        () => state().status == CephalonStatus.approving,
        what: "the approval",
      );
      session().answer(false);
      expect(await asked, isFalse);
    });

    test("Deny is a no", () async {
      await startOverChat();
      final asked = driver.approve(
        const CephalonRequest("type hello", realPointer: false),
      );
      await pumpEventQueue();

      session().answer(false);
      expect(await asked, isFalse);
    });

    test("follow a change in Settings while running", () async {
      await startOverChat();
      await app.container.read(appSettingsProvider.notifier).putAll({
        SettingKeys.cephalonApproveMode: ApproveMode.never,
      });

      expect(driver.approveMode(), ApproveMode.never);
    });

    test("stopping answers the one waiting no", () async {
      await startOverChat();
      final asked = driver.approve(
        const CephalonRequest("click 1,1", realPointer: true),
      );
      await pumpEventQueue();

      final running = session();
      seat().close();
      await running.stop();
      expect(await asked, isFalse);
    });
  });

  group("stopping", () {
    Future<void> expectLetGo() async {
      expect(seated(), isNull);
      expect(window.inBar, isFalse);
      expect(hotkey.registered, isNull);
      expect(host.released, 1);
      expect(host.ghost.hidden, isTrue);
      expect(host.ended, 1);
      expect(driver.stopped, isTrue);
      expect(driver.closed, isTrue);
    }

    test("Stop leaves the bar and lets everything go", () async {
      await startOverChat();
      final running = session();
      seat().close();
      await running.stop();

      await expectLetGo();
    });

    test("the driver ending ends it", () async {
      await startOverChat();
      final running = session();
      driver.said.add(const CephalonEnded());
      await pumpEventQueue();
      await running.stop();

      await expectLetGo();
    });

    test("the shortcut only brings the bar forward", () async {
      await startOverChat();
      hotkey.presses.add(null);
      await pumpEventQueue();

      expect(state().isOn, isTrue);
      expect(window.focused, 1);
    });
  });
}
