import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show OpenAiProvider;
import "package:entoli_app/app/voice/voice_models.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show localProject;
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/new_chat_session.dart"
    show newChatDraftProvider, newChatSessionProvider;
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:entoli_app/app/voice/talk_style.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/composer.dart"
    show ComposerBinding, ComposerModel;
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/composer_controller.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/voice/read_aloud.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/ui/voice/voice_dock.dart";
import "package:entoli_app/ui/voice/widgets/voiceprint.dart";
import "package:entoli_app/ui/voice/widgets/voice_controls.dart";

import "../fakes.dart";
import "../harness.dart";
import "../tracked_disk.dart";

/// A turn that has both said something and stopped: `isRunning` alone is false
/// before it starts too.
bool _finished(TestApp app, String id) {
  final view = app.container.read(chatControllerProvider(id));
  return !view.isRunning && (view.chat?.messages.length ?? 0) >= 2;
}

/// What the voiceprint is drawn from, which is where everything it is told ends up.
VoiceprintPainter _print(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is CustomPaint &&
                    widget.painter is VoiceprintPainter,
              ),
            )
            .painter!
        as VoiceprintPainter;

double _tallest(VoiceprintPainter painter) => [
  for (var i = 0; i < VoiceprintPainter.bars; i++) painter.height(i),
].reduce((a, b) => a > b ? a : b);

void main() {
  late TestApp app;

  setUp(() {
    app = TestApp.create(voiceModels: voiceModelIds);
  });
  tearDown(() => app.dispose());

  VoiceSeat seat() => app.container.read(voiceSeatProvider.notifier);
  SeatedVoice? seated() => app.container.read(voiceSeatProvider);

  /// The session that is on, and what it shows.
  VoiceController voice() => seated()!.session;
  VoiceViewState voiceState() => seated()!.state;

  /// Leave the page, which is what ends the session.
  Future<void> leaveVoice() async {
    seat().close();
    await pumpEventQueue();
  }

  /// Voice mode running over a chat that already exists, with the two models
  /// picked: the wait is the controller loading the chat.
  Future<String> startVoice() async {
    await app.pickVoiceModels();
    final chat = await app.seedChat();
    final id = chat.state.id;
    await waitFor(
      () => app.container.read(chatControllerProvider(id)).chat != null,
      what: "the chat to load",
    );
    await seat().open(id);
    return id;
  }

  /// Voice mode with nothing to speak into, as the new-chat screen's voice
  /// button opens it.
  Future<void> startNewVoiceChat() async {
    await app.pickVoiceModels();
    await seat().open(null);
  }

  /// Which chat the session ended up speaking into.
  String? spokenInto() => voiceState().chatId;

  /// Say [text] into a session with no chat and wait for the turn it starts; a
  /// test that ends under a live one tears the container down.
  Future<String> heard(String text) async {
    app.voice.session!.hear(text);
    await waitFor(() => spokenInto() != null, what: "the chat");
    final id = spokenInto()!;
    await waitFor(() => _finished(app, id), what: "the turn");
    return id;
  }

  /// Voice mode seated over [chat], drawn as the page holding that
  /// conversation would draw it.
  Future<void> pumpDock(WidgetTester tester, String chat) async {
    app.container.read(selectedChatIdProvider.notifier).select(chat);
    unawaited(seat().open(chat));
    await app.pump(
      tester,
      Scaffold(
        body: Consumer(
          builder: (_, ref, _) =>
              VoiceDock(seated: ref.watch(voiceSeatProvider)!),
        ),
      ),
      settle: false,
    );
  }

  group("a session with no chat yet", () {
    test("makes nothing until it hears something", () async {
      await startNewVoiceChat();

      expect(spokenInto(), isNull);
      expect(await app.repo.listChats(), isEmpty);
      expect(app.container.read(selectedChatIdProvider), isNull);
    });

    test("refuses to make its chat where voice cannot run", () async {
      final paired = TestApp.create(
        voiceModels: voiceModelIds,
        remotes: [
          RemoteChatEntry(
            chatId: "r1",
            deviceId: "desk",
            deviceName: "Desktop",
            state: makeState("r1", project: "work"),
            online: true,
          ),
        ],
      );
      addTearDown(paired.dispose);
      await paired.pickVoiceModels();
      await paired.repo.createProject("work");
      final session = paired.container.listen(
        newChatSessionProvider,
        (_, _) {},
      );
      addTearDown(session.close);
      paired.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
      await paired.container.read(projectListProvider.future);
      paired.container.read(newChatSessionProvider).pick((
        device: "desk",
        project: "work",
      ));
      await pumpEventQueue();
      expect(paired.container.read(newChatDraftProvider)?.place, (
        device: "desk",
        project: "work",
      ));

      await paired.container.read(voiceSeatProvider.notifier).open(null);
      paired.voice.session!.hear("hello");
      await waitFor(
        () =>
            paired.container.read(voiceSeatProvider)?.state.status ==
            VoiceStatus.failed,
        what: "the session to refuse a chat on another device",
      );

      expect(paired.container.read(selectedChatIdProvider), isNull);
      expect(await paired.repo.listChats(), isEmpty);
      paired.container.read(voiceSeatProvider.notifier).close();
      await pumpEventQueue();
    });

    test("leaving without a word leaves nothing behind", () async {
      await startNewVoiceChat();

      await leaveVoice();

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

        await leaveVoice();
        await startNewVoiceChat();

        expect(spokenInto(), isNull);
        final second = await heard("second");

        expect(second, isNot(first));
        expect(await app.repo.listChats(), hasLength(2));
      },
    );

    test("leaving the page shuts the session", () async {
      await startNewVoiceChat();
      final session = app.voice.session!;

      await leaveVoice();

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

    test(
      "the chat is made with the settings the new-chat screen picked",
      () async {
        final screen = app.container.listen(newChatSessionProvider, (_, _) {});
        addTearDown(screen.close);
        await app.pickVoiceModels();
        app.container.read(newChatSessionProvider).meta.value = ChatMeta(
          memoryOff: true,
        );
        await pumpEventQueue();
        await seat().open(null);

        final id = await heard("hello");

        expect((await app.savedMeta(id)).memoryOff, isTrue);
      },
    );
  });

  group("a live conversation", () {
    late FakeLiveSession live;

    /// Voice mode held by a voice of its own over a chat that exists.
    Future<void> pickLive({bool spokenOver = true}) async {
      live = app.backend.composed = FakeLiveSession(
        canBeSpokenOver: spokenOver,
      );
      // Before anything reads the settings, and in one write.
      await app.seedSettings(
        AppSettings(
          voiceStyle: VoiceStyle.conversation,
          llmProviders: [
            bareProvider("anthropic", models: ["quick"]),
          ],
          voiceTalkerProviderId: "anthropic",
          voiceTalkerModelId: "quick",
        ),
      );
    }

    Future<String> startLive({bool spokenOver = true}) async {
      await pickLive(spokenOver: spokenOver);
      return startVoice();
    }

    test("ended while it connects, it lets the devices go at once", () async {
      await pickLive();
      await app.pickVoiceModels();
      final connecting = live.connecting = Completer<void>();
      final starting = seat().open(null);
      final session = voice();
      await waitFor(() => live.instructions != null, what: "it to open");
      expect(live.microphone, isFalse);

      seat().close();
      await session.stop();
      expect(live.closed, isTrue);

      connecting.complete();
      await starting;
      expect(session.status, VoiceStatus.off);
      expect(session.state.error, isNull);
    });

    test("a realtime model holds it by itself, in the voice picked", () async {
      live = FakeLiveSession();
      final model = app.backend.speechToSpeech = FakeSpeechToSpeech(live);
      await app.seedSettings(
        AppSettings(
          voiceStyle: VoiceStyle.realtime,
          // A provider that serves realtime models.
          llmProviders: [OpenAiProvider.preset.copyWith(id: "fake")],
          voiceLiveProviderId: "fake",
          voiceLiveModelId: "gpt-realtime",
          voiceLiveVoice: "marin",
        ),
      );
      final chat = await app.seedChat();
      await seat().open(chat.state.id);

      expect(voiceState().status, VoiceStatus.listening);
      expect(model.voice, "marin");
      expect(live.microphone, isTrue);
      expect(app.voice.session, isNull, reason: "nothing else hears");
    });

    test("what the voice answers is the user's message and a reply", () async {
      final id = await startLive();
      live.say(const Answered(heard: "how are you", said: "Well, thanks."));
      await waitFor(
        () =>
            (app.container
                    .read(chatControllerProvider(id))
                    .chat
                    ?.messages
                    .length ??
                0) ==
            2,
        what: "the exchange",
      );
      await TrackedDisk.atRest();

      final chat = await app.store.load(id);
      expect(chat.messages.map((m) => (m.role, m.plainText)), [
        (MessageRole.user, "how are you"),
        (MessageRole.assistant, "Well, thanks."),
      ]);
      expect(chat.messages.first.spoken, isTrue);
      expect(chat.messages.last.author, isNotNull);
      // No turn made it, and a reload does not offer to continue one.
      expect(chat.unfinished, isFalse);
      expect(app.backend.prompts, isEmpty);
    });

    test("a hand-off is the user's own words as a turn, told back", () async {
      app.backend.scriptedEvents = [
        const TextDelta("Sunny, 24 degrees."),
        const DoneEvent(),
      ];
      final id = await startLive();
      live.say(const HandedOff("call_1", heard: "what is the weather"));
      await waitFor(() => _finished(app, id), what: "the turn");
      await waitFor(() => live.reports.length == 2, what: "the result");

      final chat = await app.store.load(id);
      expect(chat.messages.map((m) => (m.role, m.plainText)), [
        (MessageRole.user, "what is the weather"),
        (MessageRole.assistant, "Sunny, 24 degrees."),
      ]);
      expect(chat.messages.first.spoken, isTrue);
      // Answered at once, so the voice is not left waiting on the work.
      expect(live.reports.first.call, "call_1");
      expect(live.reports.last.call, isNull);
      expect(live.reports.last.result, contains("Sunny, 24 degrees."));
    });

    /// A turn that has said "Running the tests." and is at its first step.
    Future<String> startWork(Completer<void> hold) async {
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      app.backend
        ..hold = hold
        ..scriptedEvents = const [
          TextDelta("Running the tests."),
          ToolCallEvent(ToolCall(id: "c1", name: "bash")),
        ];
      final id = await startLive();
      live.say(const HandedOff("call_1", heard: "fix the build"));
      await waitFor(() => live.reports.length == 2, what: "the progress");
      return id;
    }

    test("what the agent says between its steps is told as it works", () async {
      final hold = Completer<void>();
      final id = await startWork(hold);
      expect(live.reports.last.call, isNull);
      expect(live.reports.last.result, contains("Running the tests."));

      // Said while the voice speaks, it is held, and told together.
      live.say(const VoiceSpeaking(true));
      await waitFor(
        () => voiceState().status == VoiceStatus.speaking,
        what: "the voice to speak",
      );
      app.backend
        ..push(const TextDelta("Two fail."))
        ..push(const ToolCallEvent(ToolCall(id: "c2", name: "bash")))
        ..push(const TextDelta("Fixing both."))
        ..push(const ToolCallEvent(ToolCall(id: "c3", name: "bash")));
      await waitFor(
        () =>
            app.container
                .read(chatControllerProvider(id))
                .chat!
                .messages
                .last
                .parts
                .whereType<ToolCallPart>()
                .length ==
            3,
        what: "the steps",
      );
      expect(live.reports, hasLength(2));

      live.say(const VoiceSpeaking(false));
      await waitFor(() => live.reports.length == 3, what: "the rest");
      expect(live.reports.last.result, contains("Two fail.\nFixing both."));
      expect(live.reports.last.result, isNot(contains("Running the tests.")));
    });

    test("what the user types is told, and what they say is not", () async {
      app.backend.scriptedEvents = const [TextDelta("Done."), DoneEvent()];
      final id = await startLive();
      await app.container
          .read(chatControllerProvider(id).notifier)
          .send("rename the file");
      await waitFor(() => live.reports.length == 2, what: "the result");
      expect(live.reports.first.result, contains("rename the file"));
      expect(live.reports.last.result, contains("Done."));

      live.say(const HandedOff("call_1", heard: "now delete it"));
      await waitFor(() => live.reports.length == 4, what: "the next result");
      expect(
        live.reports.where((r) => r.result.contains("now delete it")),
        isEmpty,
      );
    });

    test("what is asked for after the work waits, until wanted now", () async {
      final id = await startWork(Completer<void>());
      ChatViewState view() => app.container.read(chatControllerProvider(id));

      live.say(
        const HandedOff("call_2", heard: "then run the review", later: true),
      );
      await waitFor(() => view().queued.isNotEmpty, what: "the queued say");
      expect(view().queued.single.plainText, "then run the review");
      expect(live.reports.last.call, "call_2");
      expect(live.reports.last.result, liveAgentQueued);

      // The voice cannot send it on by itself: the user must ask.
      live.say(const SentNow("call_3", heard: ""));
      await pumpEventQueue();
      expect(live.reports.last.result, liveSendNowUnasked);
      expect(view().queued, hasLength(1));

      live.say(const SentNow("call_4", heard: "no, do it now"));
      await waitFor(() => live.reports.last.call == "call_4", what: "sent");
      expect(view().queued, isEmpty);
      expect(view().steering.single.plainText, "then run the review");
      expect(live.reports.last.result, liveAgentSteered);
    });

    test("what was asked for after is told when changed on screen", () async {
      final id = await startWork(Completer<void>());
      ChatViewState view() => app.container.read(chatControllerProvider(id));
      live.say(
        const HandedOff("call_2", heard: "then run the review", later: true),
      );
      await waitFor(() => view().queued.isNotEmpty, what: "the queued say");

      await app.container
          .read(chatControllerProvider(id).notifier)
          .removeSay(view().queued.single.id);

      await waitFor(
        () => live.reports.last.result.contains(liveWaitingChanged),
        what: "the change told",
      );
    });

    test("what the user types into a turn is told, not the app's", () async {
      final hold = Completer<void>();
      await startWork(hold);
      app.backend
        ..push(
          SteerEvent(
            userMessage(
              "a job ended",
            ).copyWith(id: "s1", sender: MessageSender.app),
          ),
        )
        ..push(SteerEvent(userMessage("skip the tests").copyWith(id: "s2")));
      await waitFor(() => live.reports.length == 3, what: "what was typed");
      expect(live.reports.last.result, contains("skip the tests"));
      expect(
        live.reports.where((r) => r.result.contains("a job ended")),
        isEmpty,
      );
    });

    test("what the voice answers during a turn is kept after it", () async {
      final hold = Completer<void>();
      final id = await startWork(hold);
      live
        ..say(const Answered(heard: "how long", said: "Not long."))
        ..say(const Answered(heard: "hm", said: ""));
      await pumpEventQueue();
      expect(
        app.container.read(chatControllerProvider(id)).chat!.messages,
        hasLength(2),
      );

      app.backend.push(const TextDelta("All fixed."));
      app.backend.push(const DoneEvent());
      hold.complete();
      await waitFor(
        () =>
            app.container
                .read(chatControllerProvider(id))
                .chat!
                .messages
                .length ==
            4,
        what: "the exchange",
      );
      await TrackedDisk.atRest();
      final chat = await app.store.load(id);
      expect(chat.messages.skip(2).map((m) => m.plainText), [
        "how long",
        "Not long.",
      ]);
      expect(live.reports.last.result, contains("All fixed."));
    });

    test(
      "what the voice answered is kept where the session ends first",
      () async {
        final hold = Completer<void>();
        final id = await startWork(hold);
        live.say(const Answered(heard: "how long", said: "Not long."));
        await pumpEventQueue();
        await leaveVoice();
        expect((await app.store.load(id)).messages, hasLength(2));

        app.backend.push(const DoneEvent());
        hold.complete();
        await waitFor(
          () =>
              app.container
                  .read(chatControllerProvider(id))
                  .chat
                  ?.messages
                  .length ==
              4,
          what: "the exchange",
        );
        await TrackedDisk.atRest();
        final chat = await app.store.load(id);
        expect(chat.messages.skip(2).map((m) => m.plainText), [
          "how long",
          "Not long.",
        ]);
      },
    );

    test("a turn left to carry on stays the chat's last message", () async {
      final hold = Completer<void>();
      final id = await startWork(hold);
      live.say(const Answered(heard: "how long", said: "Not long."));
      await pumpEventQueue();
      app.backend.push(const StepLimitEvent(50));
      hold.complete();
      await waitFor(
        () => !app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn to give up",
      );
      await pumpEventQueue();

      final chat = await app.store.load(id);
      expect(chat.messages, hasLength(2));
      expect(chat.unfinished, isTrue);
    });

    test("a turn cut off with its session is still offered", () async {
      final hold = Completer<void>();
      final id = await startWork(hold);
      live.say(const Answered(heard: "how long", said: "Not long."));
      await pumpEventQueue();
      await startNewVoiceChat();
      await waitFor(
        () => !app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn to be interrupted",
      );
      await pumpEventQueue();

      final chat = await app.store.load(id);
      expect(chat.messages, hasLength(2));
      expect(chat.unfinished, isTrue);
    });

    test("what was said around a hand-off goes to the agent with it", () async {
      final hold = Completer<void>();
      final id = await startWork(hold);
      live
        ..say(const Answered(heard: "stop the uh", said: "Stop which one?"))
        ..say(const Answered(heard: "", said: ""))
        ..say(const HandedOff("call_2", heard: "the second test"));
      await waitFor(
        () => live.reports.any((r) => r.call == "call_2"),
        what: "the hand-off",
      );
      app.backend.push(const DoneEvent());
      hold.complete();

      // Nothing read it before the turn ended, so it is a turn of its own.
      Message? say;
      await waitFor(() {
        say = app.container
            .read(chatControllerProvider(id))
            .chat!
            .messages
            .where((m) => m.plainText == "the second test")
            .firstOrNull;
        return say != null;
      }, what: "the say");
      expect(say!.voiceContext, const [
        VoiceExchange(heard: "stop the uh", said: "Stop which one?"),
      ]);
      // It went with the say, so it is not kept a second time.
      expect(
        app.container
            .read(chatControllerProvider(id))
            .chat!
            .messages
            .where((m) => m.plainText == "stop the uh"),
        isEmpty,
      );
    });

    group("a prompt", () {
      const push = ToolApproval(
        id: "a1",
        toolName: "bash",
        argumentsJson:
            '{"command":"git push --force","description":"Publish the fix"}',
        argumentsText: "git push --force",
      );

      /// The last thing the voice was told.
      String told() => live.reports.last.result;

      /// The work stopped on [event], which the voice was told of.
      Future<String> stopOn(AgentEvent event) async {
        final id = await startWork(Completer<void>());
        app.backend.push(event);
        await waitFor(() => live.reports.length == 3, what: "the prompt");
        return id;
      }

      /// The voice puts what it was told to the user.
      Future<void> speak() async {
        live
          ..say(const VoiceSpeaking(true))
          ..say(const VoiceSpeaking(false));
        await pumpEventQueue();
      }

      Future<void> choose(String answer, {int prompt = 1, String? heard}) {
        live.say(
          PromptAnswered(
            "answer",
            heard: heard ?? answer,
            prompt: prompt,
            answer: answer,
          ),
        );
        return pumpEventQueue();
      }

      test("a permission is told by its purpose, and allowed aloud", () async {
        await stopOn(const ApprovalRequestEvent(push));
        expect(told(), contains("Purpose: Publish the fix"));
        expect(told(), contains("git push --force"));
        expect(live.microphone, isTrue);

        await speak();
        await choose("allow", heard: "yes, go ahead");
        expect(app.backend.approvals, [
          (approvalId: "a1", response: ApprovalResponse.allow),
        ]);
        expect(live.reports.last.call, "answer");
        expect(told(), contains("Allowed"));
      });

      test("the voice does not answer for the user", () async {
        await stopOn(const ApprovalRequestEvent(push));
        // Said before they heard what is asked.
        await choose("allow", heard: "sounds good");
        expect(told(), contains("Not answered"));

        // Nothing said at all, once they have.
        live.say(const Answered(heard: "", said: "May I push the fix?"));
        await speak();
        await choose("allow", heard: "");
        expect(told(), contains("Not answered"));
        expect(app.backend.approvals, isEmpty);
      });

      test("only an answer it takes is taken", () async {
        await stopOn(const ApprovalRequestEvent(push));
        await speak();
        await choose("maybe", heard: "yes");
        expect(told(), contains('"deny"'));
        await choose("allow", heard: "yes", prompt: 7);
        expect(told(), contains("no prompt of that number"));
        expect(app.backend.approvals, isEmpty);

        // The same words, matched again.
        await choose("allow", heard: "");
        expect(app.backend.approvals, hasLength(1));
      });

      test("nothing is handed off until it is answered", () async {
        final id = await stopOn(const ApprovalRequestEvent(push));
        await speak();
        live.say(const HandedOff("call_2", heard: "no, open a pull request"));
        await pumpEventQueue();
        expect(told(), contains("Not handed off"));

        // What they said goes with the hand-off that follows the answer.
        await choose("deny", heard: "");
        expect(app.backend.approvals.single.response, ApprovalResponse.deny);
        live.say(const HandedOff("call_3", heard: ""));
        await pumpEventQueue();
        expect(
          app.container
              .read(chatControllerProvider(id))
              .steering
              .map((say) => say.plainText),
          ["no, open a pull request"],
        );
      });

      test("the next waits its turn, and is told with the answer", () async {
        await stopOn(const ApprovalRequestEvent(push));
        app.backend.push(
          ApprovalRequestEvent(push.copyWith(id: "a2", toolName: "webfetch")),
        );
        await pumpEventQueue();
        expect(live.reports, hasLength(3));

        await speak();
        await choose("allow");
        expect(told(), allOf(contains("prompt 2"), contains("webfetch")));
        // The first answer does not stand for the second.
        await choose("allow", prompt: 2, heard: "");
        expect(app.backend.approvals, hasLength(1));
      });

      test("one raised while the voice speaks is told after it", () async {
        await startWork(Completer<void>());
        live.say(const VoiceSpeaking(true));
        await pumpEventQueue();
        app.backend.push(const ApprovalRequestEvent(push));
        await pumpEventQueue();
        expect(live.reports, hasLength(2));

        live.say(const VoiceSpeaking(false));
        await pumpEventQueue();
        expect(told(), contains("prompt 1"));
        // What it was saying then was not the prompt.
        await choose("allow");
        expect(app.backend.approvals, isEmpty);
      });

      test("one answered on screen is over for the voice", () async {
        final id = await stopOn(const ApprovalRequestEvent(push));
        await app.container
            .read(chatControllerProvider(id).notifier)
            .respondApproval("a1", ApprovalResponse.allow);
        await pumpEventQueue();
        expect(told(), contains("Prompt 1 is over"));

        live.say(const HandedOff("call_2", heard: "then tag it"));
        await pumpEventQueue();
        expect(live.reports.last.call, "call_2");
        expect(told(), isNot(contains("Not handed off")));
      });

      test("questions are asked in turn, and sent together", () async {
        await stopOn(
          const QuestionRequestEvent(
            AskRequest(
              id: "q1",
              questions: [
                AskQuestion(
                  question: "Which branch?",
                  options: [AskOption(label: "Main", value: "master")],
                ),
                AskQuestion(
                  question: "What name?",
                  options: [AskOption(label: "Draft")],
                ),
                AskQuestion(
                  question: "Tag it?",
                  options: [AskOption(label: "Yes")],
                ),
              ],
            ),
          ),
        );
        expect(told(), contains("Which branch?"));
        expect(told(), isNot(contains("What name?")));

        await speak();
        await choose("main", heard: "the main one");
        expect(told(), contains("What name?"));
        expect(app.backend.answered, isEmpty);

        await speak();
        await choose("own_words", prompt: 2, heard: "call it nightly");
        await speak();
        await choose("skip", prompt: 3, heard: "never mind that");
        final answered = app.backend.answered.single;
        expect(answered.requestId, "q1");
        expect(answered.answers, ["master", "call it nightly", null]);
      });

      test("one already waiting is told as the voice comes on", () async {
        final id = await stopOn(const ApprovalRequestEvent(push));
        await leaveVoice();
        live = app.backend.composed = FakeLiveSession();
        await seat().open(id);
        expect(told(), contains("Publish the fix"));
      });
    });

    test("what its report says aloud is not a second reply", () async {
      final id = await startLive();
      live.say(const Answered(heard: "", said: "It is sunny, 24 degrees."));
      await pumpEventQueue();

      expect(
        app.container.read(chatControllerProvider(id)).chat?.messages,
        isEmpty,
      );
    });

    test("the microphone stays open under a voice that cancels echo", () async {
      await startLive();
      live.say(const VoiceSpeaking(true));
      await waitFor(
        () => voiceState().status == VoiceStatus.speaking,
        what: "the voice to speak",
      );
      expect(live.microphone, isTrue);
    });

    test("and shuts under one that would hear itself", () async {
      await startLive(spokenOver: false);
      live.say(const VoiceSpeaking(true));
      await waitFor(() => !live.microphone, what: "the microphone to shut");

      live.say(const VoiceSpeaking(false));
      await waitFor(() => live.microphone, what: "the microphone to open");
      expect(voiceState().status, VoiceStatus.listening);
    });

    test("ending by itself says why", () async {
      await startLive();
      live.say(const LiveEnded(Verbatim("The call dropped.")));
      await waitFor(
        () => voiceState().status == VoiceStatus.failed,
        what: "the failure",
      );
      expect(voiceState().error, "The call dropped.");
      // With nothing left to hear, the devices are let go without waiting
      // for the dock to be dismissed.
      await waitFor(() => live.closed, what: "the session closing");
    });
  });

  group("the seat", () {
    test("follows a new chat's session into the chat it makes", () async {
      await app.pickVoiceModels();
      unawaited(seat().open(null));
      await waitFor(() => app.voice.session != null, what: "the session");
      app.voice.session!.hear("hello");
      await waitFor(() => seated()?.state.chatId != null, what: "the chat");

      expect(
        app.container.read(selectedChatIdProvider),
        seated()!.state.chatId,
      );
    });

    test("a new chat after one that was made is another session", () async {
      await app.pickVoiceModels();
      unawaited(seat().open(null));
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!..hear("hello");
      await waitFor(() => seated()?.state.chatId != null, what: "the chat");

      // Back to back, as the assistant gesture does it.
      app.container.read(selectedChatIdProvider.notifier).select(null);
      unawaited(seat().open(null));
      expect(seated()!.state.chatId, isNull);
      await waitFor(() => app.voice.session != first, what: "another session");
      expect(first.disposed, isTrue);
    });

    test("another waits for the last to let the microphone go", () async {
      await app.pickVoiceModels();
      unawaited(seat().open(null));
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!;
      final letGo = first.disposing = Completer<void>();
      addTearDown(() {
        if (!letGo.isCompleted) letGo.complete();
      });

      seat().close();
      unawaited(seat().open(null));
      await pumpEventQueue();
      expect(app.voice.session, same(first));

      letGo.complete();
      await waitFor(() => app.voice.session != first, what: "the next one");
    });

    test("asked for again over its chat, the session goes on", () async {
      await app.pickVoiceModels();
      unawaited(seat().open(null));
      await waitFor(() => app.voice.session != null, what: "the session");
      final session = app.voice.session!..hear("hello");
      await waitFor(() => seated()?.state.chatId != null, what: "the chat");

      unawaited(seat().open(seated()!.state.chatId));
      await pumpEventQueue();
      expect(session.disposed, isFalse);
    });

    test("ends the session when the user leaves its chat", () async {
      await app.pickVoiceModels();
      final chat = await app.seedChat();
      final selection = app.container.read(selectedChatIdProvider.notifier);
      selection.select(chat.state.id);
      unawaited(seat().open(chat.state.id));
      await waitFor(() => app.voice.session != null, what: "the session");

      selection.select(null);
      await waitFor(() => app.voice.session!.disposed, what: "it to end");
      expect(seated(), isNull);
    });
  });

  // A `VoiceSession` is the microphone and a worker isolate, and the device has
  // one of each — so a second session starting has to take them off the first.
  test("starting a session shuts whichever one was already running", () async {
    await startVoice();
    final first = voice();
    final firstSession = app.voice.session!;

    await startNewVoiceChat();

    expect(firstSession.disposed, isTrue);
    expect(first.status, VoiceStatus.off);
    expect(app.voice.session, isNot(firstSession));
  });

  test("starting a session ends one still loading", () async {
    await app.pickVoiceModels();
    final loading = app.voice.loading = Completer<void>();
    addTearDown(() {
      if (!loading.isCompleted) loading.complete();
    });
    final chat = await app.seedChat();
    final starting = seat().open(chat.state.id);
    final first = voice();
    await app.voice.asked.future;

    app.voice.loading = null;
    await startNewVoiceChat();
    final running = app.voice.session!;
    expect(first.status, VoiceStatus.off);

    loading.complete();
    await starting;
    expect(first.status, VoiceStatus.off);
    expect(app.voice.session, isNot(running), reason: "it did load, late");
    await waitFor(
      () => app.voice.session!.disposed,
      what: "the late session to be let go",
    );
    expect(running.disposed, isFalse);
    expect(running.listening, isTrue);
  });

  test("a message read aloud is not heard by the session", () async {
    await startVoice();
    final session = app.voice.session!;
    final reader = app.container.read(readAloudProvider.notifier);

    await reader.toggle("m1", "Hello.");
    expect(session.listening, isFalse);
    expect(voiceState().paused, isFalse, reason: "nobody muted it");

    await reader.stop();
    expect(session.listening, isTrue);
  });

  group("a turn still running when the device is taken away", () {
    /// A session over a chat with a turn open on it: the backend is holding, as
    /// a real one does while the model thinks.
    Future<String> startVoiceMidTurn() async {
      app.backend
        ..scriptedEvents = [const TextDelta("Half an ans")]
        ..hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      final id = await startVoice();
      app.voice.session!.hear("the first question");
      // For the reply to have said something, not just the turn to be running:
      // `isRunning` is set before the stream is listened to.
      await waitFor(() {
        final said =
            app.container.read(chatControllerProvider(id)).chat?.messages ??
            const <Message>[];
        return said.isNotEmpty && said.last.plainText.isNotEmpty;
      }, what: "the reply to start");
      return id;
    }

    test("is interrupted rather than left running", () async {
      final id = await startVoiceMidTurn();

      await startNewVoiceChat();

      await waitFor(
        () => !app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn to be interrupted",
      );
      // Out of the backend's list, which is what takes the notification away.
      expect(app.backend.runningTurns.value, isNot(contains(id)));
    });

    test("goes on where the user ended the session", () async {
      final id = await startVoiceMidTurn();

      // However soon another is opened after it, over this chat or not.
      seat().close();
      await startNewVoiceChat();

      expect(app.container.read(chatControllerProvider(id)).isRunning, isTrue);
    });

    test("talked over, the turn after it is what the session shows", () async {
      final id = await startVoiceMidTurn();
      app.voice.session!.hear("never mind, the second question");
      await waitFor(
        () =>
            app.container
                .read(chatControllerProvider(id))
                .chat!
                .messages
                .where((m) => m.role == MessageRole.user)
                .length ==
            2,
        what: "the second question",
      );
      await waitFor(
        () => app.container.read(chatControllerProvider(id)).isRunning,
        what: "its turn",
      );

      expect(voiceState().status, VoiceStatus.thinking);
      expect(app.voice.session!.listening, isFalse);
    });

    test("is let go of before the session after the next opens", () async {
      await app.pickVoiceModels();
      final ids = [for (var i = 0; i < 3; i++) (await app.seedChat()).state.id];
      unawaited(seat().open(ids[0]));
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!;
      final letGo = first.disposing = Completer<void>();
      addTearDown(() {
        if (!letGo.isCompleted) letGo.complete();
      });

      unawaited(seat().open(ids[1]));
      await pumpEventQueue();
      unawaited(seat().open(ids[2]));
      await pumpEventQueue();
      expect(app.voice.session, same(first));

      letGo.complete();
      await waitFor(() => app.voice.session != first, what: "the last session");
    });

    test("is interrupted however slow its device is to close", () async {
      final id = await startVoiceMidTurn();
      final letGo = app.voice.session!.disposing = Completer<void>();
      addTearDown(() {
        if (!letGo.isCompleted) letGo.complete();
      });

      unawaited(seat().open(null));
      await waitFor(
        () => !app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn to be interrupted",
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
      // The phone hears its own voice as readily as it hears the person, so the
      // answer is not to listen.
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

  test(
    "a reply silent in the middle of its turn keeps the microphone shut",
    () async {
      final held = Completer<void>();
      app.backend
        ..scriptedEvents = [const TextDelta("Let me look. ")]
        ..hold = held;
      final id = await startVoice();
      final session = app.voice.session!;
      session.hear("what is in the folder");
      await waitFor(
        () => session.spoken.isNotEmpty,
        what: "the first sentence",
      );

      // It is off running a tool, and anything heard now would end its turn.
      session.fallSilent();
      await waitFor(
        () => voiceState().status != VoiceStatus.speaking,
        what: "the silence",
      );
      expect(voiceState().status, VoiceStatus.thinking);
      expect(session.listening, isFalse);

      held.complete();
      await waitFor(() => session.listening, what: "the microphone to open");
      expect(app.container.read(chatControllerProvider(id)).isRunning, isFalse);
    },
  );

  test("hushed in the middle of its turn, it opens the microphone", () async {
    final held = Completer<void>();
    app.backend
      ..scriptedEvents = [const TextDelta("Let me look. ")]
      ..hold = held;
    final id = await startVoice();
    final session = app.voice.session!;
    session.hear("what is in the folder");
    await waitFor(() => session.spoken.isNotEmpty, what: "the first sentence");

    await voice().hush();
    expect(session.listening, isTrue);

    held.complete();
    await waitFor(() => _finished(app, id), what: "the turn");
  });

  test("opened over a turn still running, it waits for it to end", () async {
    final held = Completer<void>();
    app.backend
      ..scriptedEvents = [const TextDelta("Let me look. ")]
      ..hold = held;
    final id = await startVoice();
    app.voice.session!.hear("what is in the folder");
    await waitFor(
      () => app.voice.session!.spoken.isNotEmpty,
      what: "the first sentence",
    );
    await leaveVoice();

    await seat().open(id);
    expect(voiceState().status, VoiceStatus.thinking);
    expect(app.voice.session!.listening, isFalse);

    held.complete();
    await waitFor(
      () => app.voice.session!.listening,
      what: "the microphone to open",
    );
  });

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
      await seat().open(id);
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
    await waitFor(() => seated() == null, what: "voice mode to stop");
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
    app.voice.session!.fail(const Verbatim("the microphone was taken"));
    await waitFor(
      () => voiceState().status == VoiceStatus.failed,
      what: "the failure",
    );

    expect(voiceState().error, contains("microphone was taken"));
    expect(app.voice.session!.disposed, isTrue);
  });

  test("a failure is said in the app's language", () async {
    await app.container
        .read(appSettingsProvider.notifier)
        .edit((s) => s.language = AppLanguage.greek);
    await startVoice();
    app.voice.session!.fail(LiveFailure.microphoneRefused.message);
    await waitFor(
      () => voiceState().status == VoiceStatus.failed,
      what: "the failure",
    );

    expect(
      voiceState().error,
      AppLanguage.greek.translations.model.theMicrophoneWasRefused,
    );
  });

  test("leaving voice mode closes the session", () async {
    await startVoice();
    final session = app.voice.session!;
    expect(session.disposed, isFalse);

    await voice().stop();
    expect(session.disposed, isTrue);
    expect(seated(), isNull);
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

  testWidgets("the voiceprint follows a live level", (tester) async {
    final level = ValueNotifier(0.0);
    addTearDown(level.dispose);
    await app.pump(
      tester,
      Scaffold(
        body: Voiceprint(
          state: VoiceViewState(status: VoiceStatus.listening, level: level),
        ),
      ),
      settle: false,
    );

    await tester.pump();
    expect(_tallest(_print(tester)), 0);

    level.value = 1;
    await tester.pump();
    expect(_tallest(_print(tester)), greaterThan(0.5));
  });

  group("the controls", () {
    Future<void> pumpControls(
      WidgetTester tester,
      VoiceViewState state, {
      VoidCallback? onDone,
      ValueChanged<bool>? onPaused,
    }) => app.pump(
      tester,
      Scaffold(
        body: VoiceControls(
          state: state,
          onPaused: onPaused ?? (_) {},
          onStop: () {},
          onDone: onDone ?? () {},
        ),
      ),
    );

    testWidgets("stop is dead unless there is a reply to stop", (tester) async {
      await pumpControls(
        tester,
        const VoiceViewState(status: VoiceStatus.listening),
      );
      expect(enabled(tester, buttonTipped("Stop the reply")), isFalse);

      await pumpControls(
        tester,
        const VoiceViewState(status: VoiceStatus.speaking),
      );
      expect(enabled(tester, buttonTipped("Stop the reply")), isTrue);
    });

    testWidgets("the microphone button says which way it goes", (tester) async {
      await pumpControls(
        tester,
        const VoiceViewState(status: VoiceStatus.listening),
      );
      expect(find.text("Mute"), findsOneWidget);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);

      await pumpControls(
        tester,
        const VoiceViewState(status: VoiceStatus.listening, paused: true),
      );
      expect(find.text("Listen"), findsOneWidget);
      expect(find.byIcon(Icons.mic_off_outlined), findsOneWidget);
    });

    group("the microphone button", () {
      Future<List<bool>> pressMic(
        WidgetTester tester, {
        required bool paused,
        required Duration for_,
      }) async {
        final asked = <bool>[];
        await pumpControls(
          tester,
          VoiceViewState(status: VoiceStatus.listening, paused: paused),
          onPaused: asked.add,
        );
        final press = await tester.startGesture(
          tester.getCenter(
            find.byIcon(paused ? Icons.mic_off_outlined : Icons.mic_none),
          ),
        );
        await tester.pump(for_);
        await press.up();
        await tester.pump();
        return asked;
      }

      testWidgets("held, it is open for as long as the finger is down", (
        tester,
      ) async {
        final asked = await pressMic(
          tester,
          paused: true,
          for_: const Duration(seconds: 2),
        );
        expect(asked, [false, true]);
      });

      testWidgets("tapped, it opens and stays open", (tester) async {
        final asked = await pressMic(
          tester,
          paused: true,
          for_: const Duration(milliseconds: 80),
        );
        expect(asked, [false]);
      });

      testWidgets("pressed while open, it mutes, however long", (tester) async {
        final asked = await pressMic(
          tester,
          paused: false,
          for_: const Duration(seconds: 2),
        );
        expect(asked, [true]);
      });
    });

    testWidgets("done is offered whatever the session is doing", (
      tester,
    ) async {
      var left = 0;
      // Off is the state a page that failed to start is left in, and leaving
      // is the only thing there is to do about it.
      await pumpControls(tester, const VoiceViewState(), onDone: () => left++);
      expect(enabled(tester, buttonTipped("Shut the microphone")), isFalse);

      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pump();
      expect(left, 1);
    });
  });

  testWidgets("Mute shuts the microphone from the screen", (tester) async {
    await io(tester, app.pickVoiceModels);
    final chat = await io(tester, app.seedChat);
    await pumpDock(tester, chat.state.id);
    await pumpUntil(tester, find.text("Listening"));

    await tester.tap(find.byIcon(Icons.mic_none));
    await pumpUntil(tester, find.text("Listen"));

    expect(app.voice.session!.listening, isFalse);
    expect(find.text("Paused"), findsOneWidget);
  });

  group("pausing", () {
    test("shuts the microphone, and opens it again", () async {
      await startVoice();
      voice().setPaused(true);
      expect(
        app.voice.session!.listening,
        isFalse,
        reason: "paused has to mean the device has stopped recording",
      );
      expect(voiceState().paused, isTrue);

      voice().setPaused(false);
      expect(app.voice.session!.listening, isTrue);
      expect(voiceState().paused, isFalse);
    });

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

      voice().setPaused(true);

      expect(
        app.voice.session!.hushed,
        0,
        reason: "mute is about what the phone hears, not what it is saying",
      );
      expect(voiceState().status, VoiceStatus.speaking);
    });
  });

  testWidgets("muted while the agent works, the dock says it works", (
    tester,
  ) async {
    await io(tester, app.pickVoiceModels);
    final chat = await io(tester, app.seedChat);
    final hold = app.backend.hold = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });
    await pumpDock(tester, chat.state.id);
    await pumpUntil(tester, find.text("Listening"));
    app.voice.session!.hear("say something");
    await pumpUntil(tester, find.text("Thinking"));

    await tester.tap(find.byIcon(Icons.mic_none));
    await pumpUntil(tester, find.text("Listen"));
    expect(find.text("Thinking"), findsOneWidget);
    expect(find.text("Paused"), findsNothing);

    hold.complete();
    await pumpUntil(tester, find.text("Paused"));
  });

  group("starting muted", () {
    Future<void> turnOn() => app.container
        .read(appSettingsProvider.notifier)
        .put(SettingKeys.voiceStartsMuted, true);

    test("a session opens muted, and is otherwise any other", () async {
      app.backend.scriptedEvents = [
        const TextDelta("A long answer. "),
        const DoneEvent(),
      ];
      await turnOn();
      await startVoice();
      final session = app.voice.session!;
      expect(voiceState().paused, isTrue);
      expect(session.listening, isFalse);

      voice().setPaused(false);
      expect(session.listening, isTrue);

      session.hear("go on then");
      await waitFor(
        () => session.spoken.isNotEmpty,
        what: "the reply to start being read",
      );
      expect(voiceState().paused, isFalse);
      expect(session.listening, isFalse, reason: "it is the reply's turn");
      expect(session.hushed, 0);
    });

    test("muting keeps the sentence being said", () async {
      await turnOn();
      await startVoice();

      voice()
        ..setPaused(false)
        ..setPaused(true);

      expect(app.voice.session!.listening, isFalse);
      expect(app.voice.session!.finished, 1);
    });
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

    test("a speaker picked for another voice is not asked of this one", () {
      final settings = AppSettings(voiceSpeaker: 40);
      final amy = speechModels.firstWhere((m) => m.speakers == 1);
      final many = speechModels.firstWhere((m) => m.speakers > 40);
      expect(speakerOf(SpeakOnDevice(amy), settings), 0);
      expect(speakerOf(SpeakOnDevice(many), settings), 40);
    });

    test(
      "with the speech model off it says so rather than opening silent",
      () async {
        await app.container
            .read(appSettingsProvider.notifier)
            .setVoiceModel(voiceSpeechSlot, modelOff);
        final failed = await app.container
            .read(readAloudProvider.notifier)
            .toggle("m1", "One.");

        expect(failed, isNotNull);
        expect(app.voice.session, isNull);
      },
    );
  });

  testWidgets("a paused voiceprint lies flat, and does not follow it", (
    tester,
  ) async {
    final level = ValueNotifier(0.0);
    addTearDown(level.dispose);
    await app.pump(
      tester,
      Scaffold(
        body: Voiceprint(
          state: VoiceViewState(
            status: VoiceStatus.listening,
            level: level,
            paused: true,
          ),
        ),
      ),
    );

    level.value = 1;
    await tester.pump();
    expect(
      _tallest(_print(tester)),
      0,
      reason: "a shut microphone is not something to draw a voice from",
    );
    // Nothing is moving either, which is the whole of what a wake lock held
    // over a shut microphone would otherwise be spent on.
    expect(tester.binding.transientCallbackCount, 0);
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

    // Pressing it reads this rather than watching it: an answer only right once
    // a disk scan has finished would be wrong on the first press.
    test("is ready to be pressed before anything has been drawn", () async {
      await app.pickVoiceModels();
      expect(app.container.read(voiceReadyProvider), isTrue);
    });
  });

  testWidgets(
    "with the models off the dock says so rather than opening silent",
    (tester) async {
      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .setVoiceModel(voiceSpeechSlot, modelOff),
      );
      final chat = await io(tester, app.seedChat);
      await pumpDock(tester, chat.state.id);
      await tester.pump();

      expect(find.textContaining("Settings"), findsOneWidget);
    },
  );
}
