import "dart:async";

import "package:entoli_app/app/cephalon/cephalon_desktop.dart";
import "package:entoli_app/app/cephalon/cephalon_dialogue.dart";
import "package:entoli_app/app/voice/session_failure.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_app/providers.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/l10n/translation.dart" show Verbatim;
import "package:entoli_core/model/live_voice.dart";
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

  VoiceSeat seat() => app.container.read(voiceSeatProvider.notifier);
  SeatedVoice? seated() => app.container.read(voiceSeatProvider);
  VoiceController session() => seated()!.session;
  VoiceViewState state() => seated()!.state;
  CephalonDialogue dialogue() => session().dialogue! as CephalonDialogue;

  /// Cephalon on over a chat that exists and has loaded.
  Future<String> startOverChat() async {
    await pickLiveCephalon(app);
    final chat = await app.seedChat();
    final id = chat.state.id;
    await waitFor(
      () => app.container.read(chatControllerProvider(id)).chat != null,
      what: "the chat to load",
    );
    await openCephalonOver(app, id);
    return id;
  }

  List<Message> messages(String id) =>
      app.container.read(chatControllerProvider(id)).chat?.messages ?? const [];

  group("starting", () {
    test("enters the bar, holds the shortcut and opens the driver", () async {
      await startOverChat();

      expect(state().status, VoiceStatus.listening);
      expect(window.inBar, isTrue);
      expect(window.height, cephalonBarHeight);
      expect(hotkey.registered, "ctrl+alt+space");
      expect(driver.instructions, isNotNull);
    });

    test("says it is not set up, with no model picked", () async {
      await openCephalonOver(app, null);

      expect(state().status, VoiceStatus.failed);
      expect(state().error, "Cephalon is not set up");
      expect(window.inBar, isFalse);
    });

    test("a Stop while the bar comes up leaves no bar", () async {
      final hold = window.hold = Completer<void>();
      await pickLiveCephalon(app);
      final opening = openCephalonOver(app, null);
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
      await pickLiveCephalon(app);
      final opening = openCephalonOver(app, null);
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
      await pickLiveCephalon(app);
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
      await openCephalonOver(app, id);

      final told = driver.instructions!;
      expect(told, startsWith("The conversation so far:\n"));
      expect(told, contains("Assistant: 19 word"));
      expect(told, isNot(contains("User: 0 word")));
      expect(told.length, lessThan(4100));
    });

    test("runs on with a shortcut another app holds", () async {
      hotkey.refuse = const DesktopFailure("taken");
      await startOverChat();

      expect(state().status, VoiceStatus.listening);
      expect(hotkey.registered, isNull);
    });

    test("takes no input or microphone until the driver is open", () async {
      await pickLiveCephalon(app);
      final hold = window.hold = Completer<void>();
      final opening = openCephalonOver(app, null);
      await pumpEventQueue();
      expect(state().status, VoiceStatus.starting);

      await dialogue().tell("open the mail");
      session().togglePaused();
      expect(driver.told, isEmpty);
      expect(driver.microphone, isFalse);

      hold.complete();
      await opening;
      expect(state().status, VoiceStatus.listening);
      await dialogue().tell("open the mail");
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

        expect(state().status, VoiceStatus.failed);
        expect(state().error, words);
        expect(window.inBar, isFalse);
        expect(hotkey.registered, isNull);
      });
    }

    test("a failure once it runs is said in the same words", () async {
      await startOverChat();
      driver.said.addError(const DesktopFailure("capture"));
      await waitFor(
        () => state().status == VoiceStatus.failed,
        what: "the failure",
      );

      expect(
        state().error,
        "The screen could not be captured. Check Screen recording in "
        "Settings > Cephalon.",
      );
    });

    test("any other code reads as the native half's message", () {
      const failure = DesktopFailure("invalid", "No such key: fn");
      final tr = app.container.read(translationProvider);
      expect(sessionFailure(failure).said(tr), "No such key: fn");
    });
  });

  test("what is typed reaches the driver", () async {
    await startOverChat();
    await dialogue().tell("  open the mail  ");

    await dialogue().tell("   ");
    await pumpEventQueue();

    expect(driver.told, ["open the mail"]);
    expect(state().status, VoiceStatus.thinking);
  });

  test("an answer lands in the chat with what was asked, nothing marked "
      "as spoken", () async {
    final id = await startOverChat();
    driver.said
      ..add(const Answered(heard: "open the mail", said: "Mail is open."))
      ..add(const Working(false));
    await waitFor(() => messages(id).length >= 2, what: "the exchange");

    final [asked, answer] = messages(id);
    expect(asked.role, MessageRole.user);
    expect(asked.plainText, "open the mail");
    expect(asked.spoken, isNull);
    expect(asked.voiceContext, isNull);
    expect(answer.plainText, "Mail is open.");
    expect(state().status, VoiceStatus.listening);
  });

  test("the first words make the chat a new session writes into", () async {
    await pickLiveCephalon(app);
    await openCephalonOver(app, null);
    expect(state().chatId, isNull);

    await dialogue().tell("open the mail");

    expect(state().chatId, isNotNull);
    expect(driver.told, ["open the mail"]);
  });

  test("a hand-off is sent into the chat and its end told back, the answer "
      "after it landing on its own", () async {
    final id = await startOverChat();
    driver.said.add(const HandedOff("h1", heard: "Summarise this page"));
    await waitFor(() => driver.reported.isNotEmpty, what: "the report");
    driver.said.add(const Answered(heard: "", said: "It is about tea."));
    await waitFor(
      () => messages(id).lastOrNull?.plainText == "It is about tea.",
      what: "the answer",
    );

    final asked = messages(id).where((m) => m.role == MessageRole.user);
    expect(asked.map((m) => m.plainText), ["Summarise this page"]);
    expect(driver.told, isEmpty);
    expect(state().isOn, isTrue);
  });

  test("Listen opens the driver's microphone, and Mute closes it", () async {
    await startOverChat();
    expect(driver.microphone, isFalse);
    session().togglePaused();
    expect(driver.microphone, isTrue);
    session().togglePaused();
    expect(driver.microphone, isFalse);
  });

  test("a microphone that cannot be had mutes it, saying why", () async {
    await startOverChat();
    session().togglePaused();
    driver.said.add(const Deafened(Verbatim("No microphone here.")));
    await pumpEventQueue();

    expect(state().paused, isTrue);
    expect(state().error, "No microphone here.");
    expect(state().isOn, isTrue);
  });

  group("approvals", () {
    test("are the classifier's by default, the real pointer the "
        "user's", () async {
      await startOverChat();
      expect(driver.approveMode(), ApproveMode.auto);

      final asked = driver.approve(
        const CephalonRequest("click 10,20", realPointer: true),
      );
      await pumpEventQueue();

      expect(dialogue().request.value?.realPointer, isTrue);
      expect(window.revealed, 1);
      expect(window.focused, 0, reason: "it would close what is acted on");

      dialogue().answer(true);
      expect(await asked, isTrue);
      expect(dialogue().request.value, isNull);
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
      await dialogue().tell("open the mail");
      const request = CephalonRequest(
        "click",
        realPointer: false,
        on: 'button "Inbox" in Mail',
      );

      expect(await driver.approve(request), isTrue);
      expect(dialogue().request.value, isNull);
      expect(judge.sent.single.last.text, contains("open the mail"));
      expect(judge.sent.single.last.text, contains("Inbox"));

      final asked = driver.approve(
        const CephalonRequest("click left", realPointer: false),
      );
      await waitFor(
        () => dialogue().request.value != null,
        what: "the approval",
      );
      expect(judge.sent, hasLength(2), reason: "no name is judged too");
      expect(
        judge.sent.last.last.text,
        contains("Inbox"),
        reason: "beside the actions before it",
      );
      dialogue().answer(false);
      expect(await asked, isFalse);
    });

    Future<void> say(String answer, {required String heard, int prompt = 1}) {
      driver.said.add(
        PromptAnswered("c", heard: heard, prompt: prompt, answer: answer),
      );
      return pumpEventQueue();
    }

    test("are answered by speaking, each by words of its own", () async {
      await startOverChat();
      final first = driver.approve(
        const CephalonRequest("press cmd+space", realPointer: false),
      );
      await pumpEventQueue();
      expect(driver.asked.single, contains("press cmd+space"));

      await say("allow", heard: "");
      expect(driver.answers.single, contains("Not answered"));
      expect(dialogue().request.value, isNotNull);

      await say("allow", heard: "yes, go on");
      expect(await first, isTrue);
      expect(dialogue().request.value, isNull);
      expect(driver.asked.last, isNull);

      final second = driver.approve(
        const CephalonRequest("text calculator", realPointer: false),
      );
      await pumpEventQueue();
      await say("allow", heard: "", prompt: 2);
      expect(dialogue().request.value, isNotNull);
      await say("deny", heard: "no", prompt: 2);
      expect(await second, isFalse);
    });

    test("of a hand-off's turn are answered by speaking too", () async {
      final hold = app.backend.hold = Completer<void>();
      addTearDown(hold.complete);
      app.backend.scriptedEvents = const [
        ToolCallEvent(ToolCall(id: "c1", name: "bash")),
      ];
      final id = await startOverChat();
      driver.said.add(const HandedOff("h", heard: "push it"));
      await waitFor(
        () => messages(id).any((m) => m.parts.any((p) => p is ToolCallPart)),
        what: "the turn",
      );
      await pumpEventQueue();
      app.backend.push(
        const ApprovalRequestEvent(
          ToolApproval(id: "a1", toolName: "bash", argumentsJson: "{}"),
        ),
      );
      await waitFor(() => driver.asked.isNotEmpty, what: "the prompt");

      await say("allow", heard: "yes");
      expect(app.backend.approvals, [
        (approvalId: "a1", response: ApprovalResponse.allow),
      ]);
    });

    test("Deny is a no", () async {
      await startOverChat();
      final asked = driver.approve(
        const CephalonRequest("type hello", realPointer: false),
      );
      await pumpEventQueue();

      dialogue().answer(false);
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
      expect(seated()?.state.isOn ?? false, isFalse);
      expect(window.inBar, isFalse);
      expect(hotkey.registered, isNull);
      expect(host.released, 1);
      expect(host.ghost.hidden, isTrue);
      expect(host.ended, 1);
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
      driver.said.add(const LiveEnded());
      await pumpEventQueue();
      expect(state().status, VoiceStatus.failed);
      await running.stop();

      await expectLetGo();
    });

    test("what it last did still lands", () async {
      final id = await startOverChat();
      final running = session();
      driver.said.add(const Answered(heard: "stop there", said: "Stopped."));
      seat().close();
      await running.stop();
      await waitFor(() => messages(id).length >= 2, what: "the exchange");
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
