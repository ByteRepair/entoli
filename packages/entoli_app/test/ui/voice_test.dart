import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show localProject;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/composer.dart"
    show ComposerBinding, ComposerModel;
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/composer_controller.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/voice/read_aloud.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/ui/voice/bar_motion.dart";
import "package:entoli_app/ui/voice/voice_dock.dart";
import "package:entoli_app/ui/voice/voice_look.dart";
import "package:entoli_app/ui/voice/voiceprint.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/approval_banner.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/cards/countdown.dart";
import "package:entoli_core/model/room/room_state.dart";

import "../harness.dart";

/// A turn that has both said something and stopped. `isRunning` alone is false
/// before it starts as well as after it ends.
bool _finished(TestApp app, String id) {
  final view = app.container.read(chatControllerProvider(id));
  return !view.isRunning && (view.chat?.messages.length ?? 0) >= 2;
}

/// What the voiceprint is drawn from, which is where everything it is told
/// ends up.
VoiceprintPainter _print(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.painter)
    .whereType<VoiceprintPainter>()
    .single;

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create(voiceModels: voiceModelIds));
  tearDown(() => app.dispose());

  VoiceController voice() =>
      app.container.read(voiceControllerProvider.notifier);

  VoiceViewState voiceState() => app.container.read(voiceControllerProvider);

  /// Voice mode over a chat that already exists, with the two models picked.
  Future<String> startVoice() async {
    await app.pickVoiceModels();
    final id = (await app.seedChat()).state.id;
    await app.startVoice(id);
    return id;
  }

  /// Voice mode with nothing to speak into, which is what the new-chat screen's
  /// circle opens.
  Future<void> startNewVoiceChat() async {
    await app.pickVoiceModels();
    await app.startVoice(null);
  }

  /// Say [text] into a session with no chat and wait for the turn it starts to
  /// be over. The turn rather than the chat, because a test that ends under a
  /// live one tears the container down beneath it.
  Future<String> heard(String text) async {
    app.voice.session!.hear(text);
    await waitFor(() => voiceState().chatId != null, what: "the chat");
    final id = voiceState().chatId!;
    await waitFor(() => _finished(app, id), what: "the turn");
    return id;
  }

  group("a session with no chat yet", () {
    test("makes nothing until it hears something", () async {
      await startNewVoiceChat();

      expect(voiceState().chatId, isNull);
      expect(await app.repo.listChats(), isEmpty);
      expect(app.container.read(selectedChatIdProvider), isNull);
    });

    test("leaving without a word leaves nothing behind", () async {
      await startNewVoiceChat();

      await voice().stop();

      expect(await app.repo.listChats(), isEmpty);
    });

    test(
      "the first word makes the chat, selects it and says it into it",
      () async {
        app.backend.scriptedEvents = [
          const TextDelta("Right away."),
          const DoneEvent(),
        ];
        await startNewVoiceChat();

        final id = await heard("list the files");

        expect((await app.repo.listChats()).single.id, id);
        expect(app.container.read(selectedChatIdProvider), id);
        final messages = app.container
            .read(chatControllerProvider(id))
            .chat!
            .messages;
        expect(messages.first.plainText, "list the files");
        expect(messages.first.spoken, isTrue);
        expect(messages.last.plainText, "Right away.");
      },
    );

    test(
      "a second session does not go on speaking into the first chat",
      () async {
        await startNewVoiceChat();
        final first = await heard("first");

        await voice().stop();
        await startNewVoiceChat();

        expect(voiceState().chatId, isNull);
        final second = await heard("second");

        expect(second, isNot(first));
        expect(await app.repo.listChats(), hasLength(2));
      },
    );

    test("leaving shuts the session", () async {
      await startNewVoiceChat();
      final session = app.voice.session!;

      await voice().stop();

      expect(session.disposed, isTrue);
    });

    // The microphone is still open while the chat is being written down, so a
    // second utterance arrives to find none made yet.
    test("two words in quick succession make one chat, not two", () async {
      await startNewVoiceChat();

      app.voice.session!.hear("first");
      await heard("second");

      expect(await app.repo.listChats(), hasLength(1));
    });

    test("what it hears is spoken into the project being shown", () async {
      await app.repo.createProject("work");
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
      await startNewVoiceChat();

      await heard("hello");

      expect((await app.repo.listChats()).single.project, "work");
    });
  });

  group("where voice mode is", () {
    // One microphone and one worker isolate, so a second takes them off the
    // first.
    test("starting in another chat ends it in the first", () async {
      await startVoice();
      final first = app.voice.session!;

      await startNewVoiceChat();

      expect(first.disposed, isTrue);
      expect(app.voice.session, isNot(first));
      expect(voiceState().chatId, isNull);
      expect(voiceState().status, VoiceStatus.listening);
    });

    test("leaving the chat ends it, and the chat's turn goes on", () async {
      app.backend.scriptedEvents = [const TextDelta("Half an ans")];
      final hold = app.holdTurns();
      final id = await startVoice();
      final session = app.voice.session!;
      session.hear("the first question");
      ChatViewState view() => app.container.read(chatControllerProvider(id));
      await waitFor(
        () => view().chat?.messages.lastOrNull?.plainText == "Half an ans",
        what: "the reply to start",
      );

      app.container.read(selectedChatIdProvider.notifier).select(null);
      await waitFor(() => session.disposed, what: "the session to end");

      expect(voiceState().status, VoiceStatus.off);
      expect(view().isRunning, isTrue);
      hold.complete();
      await waitFor(() => !view().isRunning, what: "the turn");
    });

    test("a project with no voice here ends a session with no chat", () async {
      await startNewVoiceChat();
      app.container.read(selectedProjectProvider.notifier).select((
        device: "elsewhere",
        project: null,
      ));
      await waitFor(
        () => voiceState().status == VoiceStatus.off,
        what: "the session to end",
      );
    });
  });

  test(
    "the language Settings picked is what the session is started in",
    () async {
      await app.container
          .read(appSettingsProvider.notifier)
          .setVoiceLanguage("el-GR");
      await startVoice();

      expect(app.voice.startedIn, "el-GR");
    },
  );

  group("a spoken turn", () {
    test("is an ordinary turn: same records, same log", () async {
      app.backend.scriptedEvents = [
        const TextDelta("Right away."),
        const DoneEvent(),
      ];
      final id = await startVoice();
      app.voice.session!.hear("list the files");
      await waitFor(() => _finished(app, id), what: "the turn");

      final chat = await app.store.load(id);
      expect(chat.messages.map((m) => m.role), [
        MessageRole.user,
        MessageRole.assistant,
      ]);
      expect(chat.messages.first.plainText, "list the files");
      expect(chat.messages.last.plainText, "Right away.");
      // Closed like any other turn, so a reload does not offer to continue it.
      expect(chat.unfinished, isFalse);
    });

    test("is spoken a sentence at a time, and only what was said", () async {
      app.backend.scriptedEvents = [
        const ReasoningDelta("thinking about it"),
        const ReasoningEnd(text: "thinking about it"),
        const TextDelta("Two files. "),
        const TextDelta("Both are Dart.\n```sh\nls -l\n```\n"),
        const DoneEvent(),
      ];
      final id = await startVoice();
      app.voice.session!.hear("what is here");
      await waitFor(() => _finished(app, id), what: "the turn");
      await waitFor(
        () => app.voice.session!.spoken.length >= 2,
        what: "both sentences",
      );

      expect(app.voice.session!.spoken, ["Two files.", "Both are Dart."]);
    });
  });

  test(
    "the microphone is shut for as long as it is not the user's turn",
    () async {
      final held = Completer<void>();
      // No DoneEvent: the turn is left open on the hold, the way a real one is
      // while the backend is still working.
      app.backend
        ..scriptedEvents = [const TextDelta("A long answer. ")]
        ..hold = held;
      final id = await startVoice();
      expect(
        app.voice.session!.listening,
        isTrue,
        reason: "waiting to be spoken to",
      );

      app.voice.session!.hear("go on then");
      // A turn running, and then a reply being read out. The phone hears its own
      // voice as readily as it hears the person, so the answer is not to listen:
      // everything that used to decide which sounds to ignore was a guess.
      await waitFor(
        () => !app.voice.session!.listening,
        what: "the microphone to shut",
      );
      await waitFor(
        () => app.voice.session!.spoken.isNotEmpty,
        what: "the reply to start being read",
      );
      expect(app.voice.session!.listening, isFalse);

      held.complete();
      await waitFor(
        () => !app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn to finish",
      );
      app.voice.session!.fallSilent();
      await waitFor(
        () => app.voice.session!.listening,
        what: "the microphone to open again",
      );
    },
  );

  test("a turn that says nothing out loud still hands the turn back", () async {
    // Nothing to read out, so silence is never reported — and without an
    // answer to that the microphone would never open again.
    app.backend.scriptedEvents = [const DoneEvent()];
    final id = await startVoice();
    app.voice.session!.hear("run something");
    await waitFor(
      () => !app.container.read(chatControllerProvider(id)).isRunning,
      what: "the turn",
    );

    await waitFor(
      () => app.voice.session!.listening,
      what: "the microphone to open again",
    );
    expect(voiceState().status, VoiceStatus.listening);
  });

  test(
    "a reply that was already written is not read out on the way in",
    () async {
      await app.pickVoiceModels();
      final made = await app.repo.createChat();
      await app.writeChat(
        made.copyWith(
          messages: [
            Message(
              id: "u",
              role: MessageRole.user,
              createdAt: DateTime(2026),
              parts: const [MessagePart.text(text: "what is here")],
            ),
            Message(
              id: "a",
              role: MessageRole.assistant,
              createdAt: DateTime(2026),
              parts: const [
                MessagePart.text(text: "Two files. Both are Dart."),
              ],
            ),
          ],
        ),
        finished: false,
      );
      final id = made.state.id;
      await waitFor(
        () => app.container.read(chatControllerProvider(id)).chat != null,
        what: "the chat to load",
      );
      await voice().start();
      await pumpEventQueue();

      // Entering voice mode over a finished reply, or carrying on an interrupted
      // turn, must not read what is already there back from the top.
      expect(app.voice.session!.spoken, isEmpty);
    },
  );

  test("the process is held open while listening, and let go after", () async {
    await startVoice();
    expect(app.work.listened, [true]);

    await voice().stop();
    // Released, not merely abandoned: a hold nobody lets go of leaves the
    // notification up and the cached engine never evicted again.
    expect(app.work.listened, [true, false]);
  });

  test("the notification's Stop leaves voice mode and nothing else", () async {
    await startVoice();

    app.work.stop(BackgroundJob.voice);
    await waitFor(
      () => voiceState().status == VoiceStatus.off,
      what: "voice mode to stop",
    );
    expect(app.voice.session!.disposed, isTrue);
  });

  test("hushing stops the speech without leaving voice mode", () async {
    await startVoice();

    await voice().hush();

    expect(app.voice.session!.hushed, 1);
    expect(voiceState().status, isNot(VoiceStatus.off));
  });

  test("a failure mid-session says what it was", () async {
    await startVoice();
    app.voice.session!.fail("the microphone was taken");
    await waitFor(
      () => voiceState().status == VoiceStatus.failed,
      what: "the failure",
    );

    expect(voiceState().error, contains("microphone was taken"));
    expect(app.voice.session!.disposed, isTrue);
  });

  test("leaving voice mode closes the session", () async {
    await startVoice();
    final session = app.voice.session!;
    expect(session.disposed, isFalse);

    await voice().stop();
    expect(session.disposed, isTrue);
    expect(voiceState().status, VoiceStatus.off);
  });

  test(
    "a session that will not close does not keep the next waiting",
    () async {
      final id = await startVoice();
      app.voice.session!.refusal = "the device is gone";
      await voice().stop();

      await voice().start(id);
      expect(voiceState().status, VoiceStatus.listening);
    },
  );

  test("a reply that failed says so while the conversation goes on", () {
    const went = VoiceViewState(
      status: VoiceStatus.listening,
      error: "over quota",
    );
    expect(VoiceLook.of(went).hint?.english, "over quota");
  });

  test(
    "a model that will not load says so rather than opening silent",
    () async {
      app.voice.refusal = "Entoli was not allowed to use the microphone.";
      await startVoice();

      final state = voiceState();
      expect(state.status, VoiceStatus.failed);
      expect(state.error, contains("microphone"));
    },
  );

  group("the dock", () {
    Future<void> inPane(WidgetTester tester) =>
        app.pump(tester, const ChatPage(), settle: false);

    /// Voice mode over a chat in the pane, over [FakeVoice].
    Future<String> upIn(WidgetTester tester) async {
      final id = await io(tester, startVoice);
      await inPane(tester);
      await pumpUntil(tester, find.text("Listening"));
      return id;
    }

    testWidgets("takes the composer's place, and gives it back", (
      tester,
    ) async {
      await io(tester, app.pickVoiceModels);
      await io(tester, app.openSomeChat);
      await app.pump(tester, const ChatPage());
      await pumpUntil(tester, find.byType(Composer));
      await tester.tap(find.byTooltip("Voice mode"));
      await pumpUntil(tester, find.text("Listening"));
      expect(find.byType(Composer), findsNothing);

      await tester.tap(find.text("Done"));
      await pumpUntil(tester, find.byType(Composer));
      expect(find.byType(VoiceDock), findsNothing);
      expect(app.voice.session!.disposed, isTrue);
    });

    testWidgets("Back is Done", (tester) async {
      await upIn(tester);
      await tester.binding.handlePopRoute();
      await pumpUntil(tester, find.byType(Composer));
      expect(app.voice.session!.disposed, isTrue);
    });

    testWidgets("follows the chat the first word makes", (tester) async {
      app.backend.scriptedEvents = const [TextDelta("Hello."), DoneEvent()];
      await io(tester, startNewVoiceChat);
      await inPane(tester);
      await pumpUntil(tester, find.text("Listening"));

      app.voice.session!.hear("good morning");
      await pumpUntil(tester, find.text("good morning"));
      expect(find.byType(VoiceDock), findsOneWidget);
      expect(find.byType(Composer), findsNothing);
      await pumpUntil(tester, find.text("Hello."));
    });

    testWidgets("goes on under a page pushed over it", (tester) async {
      app.backend.scriptedEvents = const [
        TextDelta("Right away."),
        DoneEvent(),
      ];
      await upIn(tester);
      unawaited(
        Navigator.of(
          tester.element(find.byType(ChatPage)),
        ).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      app.voice.session!.hear("list the files");
      await tester.runAsync(
        () => waitFor(
          () => app.voice.session!.spoken.isNotEmpty,
          what: "the reply",
        ),
      );
    });

    testWidgets("leaves a question its place, to be answered", (tester) async {
      app.backend.scriptedEvents = const [
        QuestionRequestEvent(
          AskRequest(
            id: "q",
            questions: [
              AskQuestion(
                question: "Keep the cache?",
                options: [AskOption(label: "Keep it")],
              ),
            ],
          ),
        ),
      ];
      app.holdTurns();
      await upIn(tester);
      app.voice.session!.hear("clean the build");
      await pumpUntil(tester, find.text("Keep the cache?"));

      expect(find.byTooltip("Back to typing"), findsOneWidget);
      await tester.tap(find.text("Keep it"));
      await tester.pump();
      await tester.tap(find.text("Send"));
      await tester.pump();
      expect(app.backend.answered.single.answers, ["Keep it"]);
    });

    testWidgets("leaves an approval above it, to be answered", (tester) async {
      app.backend.scriptedEvents = const [
        ApprovalRequestEvent(
          ToolApproval(
            id: "ap",
            toolName: "bash",
            argumentsText: "flutter clean",
          ),
        ),
      ];
      app.holdTurns();
      await upIn(tester);
      app.voice.session!.hear("clean the build");
      await pumpUntil(tester, find.byType(ApprovalBanner));

      expect(find.byType(VoiceDock), findsOneWidget);
      await tester.tap(find.text("Deny"));
      await tester.pump();
      expect(app.backend.approvals, isNotEmpty);
    });

    testWidgets("a card lands in the conversation over it", (tester) async {
      app.backend.scriptedEvents = [
        const ToolCallEvent(
          ToolCall(id: "t", name: "timer", argumentsText: "{}"),
        ),
        ToolResultEvent(
          ToolResult(
            callId: "t",
            returnCode: 0,
            output: "",
            card: Countdown(
              endsAt: DateTime(2020),
              length: const Duration(minutes: 5),
              label: "Tea",
            ).card,
          ),
        ),
        const DoneEvent(),
      ];
      final id = await upIn(tester);
      app.voice.session!.hear("show me");
      await pumpUntil(tester, find.text("Tea"));
      expect(find.byType(VoiceDock), findsOneWidget);
      await tester.runAsync(
        () async =>
            app.container.read(chatControllerProvider(id).notifier).turnDone,
      );
    });

    testWidgets("says why a session would not start", (tester) async {
      app.voice.refusal = "Entoli was not allowed to use the microphone.";
      await io(tester, startVoice);
      await inPane(tester);
      await pumpUntil(tester, find.text("Failed"));
      expect(find.textContaining("not allowed"), findsOneWidget);
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: "nothing moves where nothing is heard",
      );
    });

    testWidgets("with no models picked it says so", (tester) async {
      final chat = await io(tester, app.seedChat);
      await io(tester, () => app.startVoice(chat.state.id));
      await inPane(tester);
      await pumpUntil(tester, find.textContaining("Settings"));
    });

    testWidgets("Mute shuts the microphone, and the bars lie still", (
      tester,
    ) async {
      await upIn(tester);
      await tester.tap(find.text("Mute"));
      await pumpUntil(tester, find.text("Paused"));

      expect(app.voice.session!.listening, isFalse);
      expect(find.text("Listen"), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets("Stop is for a reply being read out", (tester) async {
      app.backend.scriptedEvents = const [
        TextDelta("A whole sentence. "),
        DoneEvent(),
      ];
      await upIn(tester);
      final stop = find.ancestor(
        of: find.text("Stop"),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
      expect(tester.widget<ButtonStyleButton>(stop).enabled, isFalse);

      app.voice.session!.hear("say something");
      await pumpUntil(tester, find.text("Speaking"));
      await tester.tap(stop);
      expect(app.voice.session!.hushed, 1);
    });

    testWidgets("with Touch to speak Talk is held", (tester) async {
      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .setVoicePushToTalk(true),
      );
      await io(tester, startVoice);
      await inPane(tester);
      await pumpUntil(tester, find.text("Ready"));
      expect(find.text("Mute"), findsNothing);

      // Down and up rather than a tap: the microphone is open for as long as
      // the finger is on it.
      final finger = await tester.startGesture(
        tester.getCenter(find.text("Talk")),
      );
      await tester.pump();
      expect(app.voice.session!.listening, isTrue);

      await finger.up();
      await tester.pump();
      expect(app.voice.session!.listening, isFalse);
    });

    testWidgets("the bars follow a live level", (tester) async {
      await upIn(tester);
      const middle = VoiceprintPainter.bars ~/ 2;
      final quiet = _print(tester).heightOf(middle);
      app.voice.session!.level.value = 1;
      expect(_print(tester).heightOf(middle), greaterThan(quiet));
    });
  });

  test("every state's bars stay within the voiceprint, and close a cycle", () {
    const motions = <BarMotion>[
      StillBars(),
      RisingBars(),
      TravellingBars(),
      VoicedBars(unknown: 0.5),
    ];
    for (final motion in motions) {
      for (var along = 0.0; along <= 1; along += 0.125) {
        for (final level in [null, 0.0, 1.0]) {
          double at(double phase) => motion.height(along, phase, level);
          expect(at(1), closeTo(at(0), 1e-9), reason: "$motion");
          for (var phase = 0.0; phase <= 1; phase += 0.125) {
            expect(at(phase), inInclusiveRange(0, 1), reason: "$motion");
          }
        }
      }
    }
  });

  group("pausing", () {
    test("shuts the microphone, and opens it again", () async {
      await startVoice();

      await voice().setPaused(true);
      expect(
        app.voice.session!.listening,
        isFalse,
        reason: "paused has to mean the device has stopped recording",
      );
      expect(voiceState().paused, isTrue);

      await voice().setPaused(false);
      expect(app.voice.session!.listening, isTrue);
      expect(voiceState().paused, isFalse);
    });

    test(
      "a fresh session is listening, whatever the last one was doing",
      () async {
        await startVoice();
        await voice().setPaused(true);
        await voice().stop();

        await voice().start();
        expect(voiceState().paused, isFalse);
      },
    );

    test("shuts the microphone and nothing else: the reply goes on", () async {
      app.backend.scriptedEvents = [
        const TextDelta("A whole sentence. "),
        const DoneEvent(),
      ];
      await startVoice();
      app.voice.session!.hear("say something");
      await waitFor(
        () => app.voice.session!.spoken.isNotEmpty,
        what: "the reply to start being read",
      );

      await voice().setPaused(true);

      expect(
        app.voice.session!.hushed,
        0,
        reason: "mute is about what the phone hears, not what it is saying",
      );
      expect(voiceState().status, VoiceStatus.speaking);
    });
  });

  group("touch to speak", () {
    Future<void> turnOn() => app.container
        .read(appSettingsProvider.notifier)
        .setVoicePushToTalk(true);

    test("a session opens with the microphone shut", () async {
      await turnOn();
      await startVoice();

      expect(app.voice.session!.listening, isFalse);
      final view = voiceState();
      expect(view.paused, isTrue);
      expect(view.pushToTalk, isTrue);
      expect(
        VoiceLook.of(view).word.english,
        "Ready",
        reason: "nobody paused it",
      );
    });

    test("holding opens the microphone and stops the reply", () async {
      app.backend.scriptedEvents = [
        const TextDelta("A long answer. "),
        const DoneEvent(),
      ];
      await turnOn();
      await startVoice();

      // Held once to say something, which is the only way in with the
      // microphone shut.
      await voice().talk(true);
      app.voice.session!.hear("go on then");
      await waitFor(
        () => app.voice.session!.spoken.isNotEmpty,
        what: "the reply to start being read",
      );

      await voice().talk(true);
      expect(
        app.voice.session!.hushed,
        greaterThan(0),
        reason: "whoever holds the button down is about to talk over it",
      );
      expect(app.voice.session!.listening, isTrue);
    });

    test("releasing keeps the sentence it was held for", () async {
      await turnOn();
      await startVoice();

      await voice().talk(true);
      await voice().talk(false);

      expect(app.voice.session!.listening, isFalse);
      expect(app.voice.session!.finished, 1);
      expect(voiceState().paused, isTrue);
    });

    test(
      "turning it off under a running session opens the microphone",
      () async {
        await turnOn();
        await startVoice();
        expect(app.voice.session!.listening, isFalse);

        await app.container
            .read(appSettingsProvider.notifier)
            .setVoicePushToTalk(false);
        await waitFor(
          () => app.voice.session!.listening,
          what: "the microphone to open",
        );

        final view = voiceState();
        expect(view.pushToTalk, isFalse);
        expect(view.paused, isFalse);
      },
    );
  });

  group("reading one message out", () {
    Future<void> pickSpeech() => app.pickVoiceModels();

    test("speaks it with no microphone open", () async {
      await pickSpeech();
      final failed = await app.container
          .read(readAloudProvider.notifier)
          .toggle("m1", "Hello there. How are you?");

      expect(failed, isNull);
      // The whole of what makes this not voice mode.
      expect(app.voice.listeningWith, isNull);
      expect(app.voice.session!.spoken.join(" "), "Hello there. How are you?");
      expect(app.container.read(readAloudProvider), "m1");
    });

    test("pressing the same one again stops it", () async {
      await pickSpeech();
      final reader = app.container.read(readAloudProvider.notifier);
      await reader.toggle("m1", "One.");
      final session = app.voice.session!;

      await reader.toggle("m1", "One.");
      expect(app.container.read(readAloudProvider), isNull);
      expect(session.disposed, isTrue);
    });

    test("the model is let go once the message has been read", () async {
      await pickSpeech();
      await app.container.read(readAloudProvider.notifier).toggle("m1", "One.");
      final session = app.voice.session!;

      session.fallSilent();
      await waitFor(() => session.disposed, what: "the session to be let go");
      expect(app.container.read(readAloudProvider), isNull);
    });

    test(
      "with no speech model picked it says so rather than opening silent",
      () async {
        final failed = await app.container
            .read(readAloudProvider.notifier)
            .toggle("m1", "One.");

        expect(failed, isNotNull);
        expect(app.voice.session, isNull);
      },
    );
  });

  group("the composer's voice button", () {
    Future<void> pumpComposer(WidgetTester tester, ComposerModel model) =>
        app.pump(
          tester,
          Scaffold(
            body: Composer(
              model: model,
              binding: ComposerBinding(
                agentSpeaking: false,
                onSend: (_, _) {},
                onAbort: () {},
                onVoice: () {},
              ),
            ),
          ),
        );

    testWidgets("goes when there is a message to send instead", (tester) async {
      final text = ComposerController();
      addTearDown(text.dispose);
      final model = ComposerModel(text, pick: (_) async => []);
      addTearDown(model.dispose);
      await pumpComposer(tester, model);
      expect(find.byTooltip("Voice mode"), findsOneWidget);

      await tester.enterText(find.byType(TextField), "hello");
      await tester.pumpAndSettle();
      expect(find.byTooltip("Voice mode"), findsNothing);

      // Whitespace is not a message either.
      await tester.enterText(find.byType(TextField), "   ");
      await tester.pumpAndSettle();
      expect(find.byTooltip("Voice mode"), findsOneWidget);

      await tester.enterText(find.byType(TextField), "");
      await tester.pumpAndSettle();
      expect(find.byTooltip("Voice mode"), findsOneWidget);
    });

    // Pressing it reads this rather than watching it, so an answer that is
    // only right once a disk scan has finished is one the first press gets
    // wrong. Read with nothing pumped, which is where that used to show.
    test("is ready to be pressed before anything has been drawn", () async {
      await app.pickVoiceModels();
      expect(app.container.read(voiceReadyProvider), isTrue);
    });
  });
}
