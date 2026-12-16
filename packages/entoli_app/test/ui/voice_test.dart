import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show localProject;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/voice/talk_style.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/composer.dart"
    show ComposerBinding, ComposerModel;
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/composer_controller.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/voice/read_aloud.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/ui/voice/voice_look.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/ui/voice/voice_dock.dart";
import "package:entoli_app/ui/voice/widgets/voiceprint.dart";
import "package:entoli_app/ui/voice/widgets/voice_controls.dart";

import "../fakes.dart";
import "../harness.dart";

/// A turn that has both said something and stopped. `isRunning` alone is false
/// before it starts as well as after it ends.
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

  /// One listener per session, standing in for the page that would be watching
  /// it. `voiceControllerProvider` is auto-disposed, so a bare `read` in a test
  /// is gone before the next line runs — a mounted page holds it by watching,
  /// and nothing here is mounted. Dropped with the container in `tearDown`.
  final sessions = <String?, ProviderSubscription<VoiceViewState>>{};
  final openings = <String?, VoiceOpening>{};

  setUp(() {
    sessions.clear();
    openings.clear();
    app = TestApp.create(voiceModels: voiceModelIds);
  });
  tearDown(() => app.dispose());

  VoiceOpening openingOf(String? chat) =>
      openings.putIfAbsent(chat, () => VoiceOpening(chat));

  /// The session for [chat], held. Every test reaches one through here.
  ProviderSubscription<VoiceViewState> hold(String? chat) =>
      sessions.putIfAbsent(
        chat,
        () => app.container.listen(
          voiceControllerProvider(openingOf(chat)),
          (_, _) {},
        ),
      );

  VoiceController voiceOf(String? chat) {
    hold(chat);
    return app.container.read(
      voiceControllerProvider(openingOf(chat)).notifier,
    );
  }

  /// What that session is showing, read through the subscription so it is
  /// flushed first — these are read after async hops.
  VoiceViewState voiceState(String? chat) => hold(chat).read();

  /// Leave the page — which is the last watcher going, and so what disposes the
  /// session. `pumpEventQueue` because riverpod schedules the disposal rather
  /// than doing it on the spot, and a single microtask is the weakest thing
  /// that could work.
  Future<void> leaveVoice() async {
    sessions.remove(null)?.close();
    await pumpEventQueue();
  }

  /// Voice mode running over a chat that already exists, with the two models
  /// picked. The wait is not decoration: the controller loads the chat
  /// asynchronously, and this is the state the page would be in by the time
  /// anyone spoke.
  Future<String> startVoice() async {
    await app.pickVoiceModels();
    final chat = await app.seedChat();
    final id = chat.state.id;
    await waitFor(
      () => app.container.read(chatControllerProvider(id)).chat != null,
      what: "the chat to load",
    );
    await voiceOf(id).start();
    return id;
  }

  /// Voice mode with nothing to speak into, which is what the new-chat screen's
  /// voice button opens. Its opening names no chat, and stays that way until it
  /// hears something.
  Future<VoiceController> startNewVoiceChat() async {
    await app.pickVoiceModels();
    final voice = voiceOf(null);
    await voice.start();
    return voice;
  }

  /// Which chat the session ended up speaking into.
  String? spokenInto() => voiceState(null).chatId;

  /// Say [text] into a session with no chat and wait for the turn it starts to
  /// be over. The turn rather than the chat, because a test that ends under a
  /// live one tears the container down beneath it.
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
    app.container.read(voiceSeatProvider.notifier).open(chat);
    await app.pump(
      tester,
      Scaffold(
        body: VoiceDock(
          opening: app.container.read(voiceSeatProvider)!.opening,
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
      const key = "connecting";
      final starting = voiceOf(key).start();
      await waitFor(() => live.instructions != null, what: "it to open");
      expect(live.microphone, isFalse);

      await voiceOf(key).stop();
      expect(live.closed, isTrue);

      connecting.complete();
      await starting;
      expect(voiceState(key).status, VoiceStatus.off);
      expect(voiceState(key).error, isNull);
    });

    test("a realtime model holds it by itself, in the voice picked", () async {
      live = FakeLiveSession();
      final model = app.backend.speechToSpeech = FakeSpeechToSpeech(live);
      await app.seedSettings(
        AppSettings(
          voiceStyle: VoiceStyle.realtime,
          voiceLiveProviderId: "fake",
          voiceLiveModelId: "live",
          voiceLiveVoice: "marin",
        ),
      );
      final chat = await app.seedChat();
      await voiceOf(chat.state.id).start();

      expect(voiceState(chat.state.id).status, VoiceStatus.listening);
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
      expect(live.reports.first.handOff, "call_1");
      expect(live.reports.last.handOff, isNull);
      expect(live.reports.last.result, contains("Sunny, 24 degrees."));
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
        () => voiceState(sessions.keys.single).status == VoiceStatus.speaking,
        what: "the voice to speak",
      );
      expect(live.microphone, isTrue);
    });

    test("and shuts under one that would hear itself", () async {
      final id = await startLive(spokenOver: false);
      live.say(const VoiceSpeaking(true));
      await waitFor(() => !live.microphone, what: "the microphone to shut");

      live.say(const VoiceSpeaking(false));
      await waitFor(() => live.microphone, what: "the microphone to open");
      expect(voiceState(id).status, VoiceStatus.listening);
    });

    test("ending by itself says why", () async {
      final id = await startLive();
      live.say(const LiveEnded("The call dropped."));
      await waitFor(
        () => voiceState(id).status == VoiceStatus.failed,
        what: "the failure",
      );
      expect(voiceState(id).error, "The call dropped.");
      // With nothing left to hear, the devices are let go without waiting
      // for the dock to be dismissed.
      await waitFor(() => live.closed, what: "the session closing");
    });
  });

  group("the seat", () {
    VoiceSeatState? seat() => app.container.read(voiceSeatProvider);

    test("follows a new chat's session into the chat it makes", () async {
      await app.pickVoiceModels();
      app.container.read(voiceSeatProvider.notifier).open(null);
      await waitFor(() => app.voice.session != null, what: "the session");
      app.voice.session!.hear("hello");
      await waitFor(() => seat()?.chatId != null, what: "the chat");

      expect(seat()!.opening.chatId, isNull);
      expect(app.container.read(selectedChatIdProvider), seat()!.chatId);
    });

    test("a new chat after one that was made is another session", () async {
      await app.pickVoiceModels();
      final voice = app.container.read(voiceSeatProvider.notifier)..open(null);
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!..hear("hello");
      await waitFor(() => seat()?.chatId != null, what: "the chat");

      // Back to back, as the assistant gesture does it.
      app.container.read(selectedChatIdProvider.notifier).select(null);
      voice.open(null);
      expect(seat()!.chatId, isNull);
      await waitFor(() => app.voice.session != first, what: "another session");
      expect(first.disposed, isTrue);
    });

    test("another waits for the last to let the microphone go", () async {
      await app.pickVoiceModels();
      final voice = app.container.read(voiceSeatProvider.notifier)..open(null);
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!;
      final letGo = first.disposing = Completer<void>();
      addTearDown(() {
        if (!letGo.isCompleted) letGo.complete();
      });

      voice
        ..close()
        ..open(null);
      await pumpEventQueue();
      expect(app.voice.session, same(first));

      letGo.complete();
      await waitFor(() => app.voice.session != first, what: "the next one");
    });

    test("asked for again over its chat, the session goes on", () async {
      await app.pickVoiceModels();
      final voice = app.container.read(voiceSeatProvider.notifier)..open(null);
      await waitFor(() => app.voice.session != null, what: "the session");
      final session = app.voice.session!..hear("hello");
      await waitFor(() => seat()?.chatId != null, what: "the chat");

      voice.open(seat()!.chatId);
      await pumpEventQueue();
      expect(session.disposed, isFalse);
    });

    test("ends the session when the user leaves its chat", () async {
      await app.pickVoiceModels();
      final chat = await app.seedChat();
      final selection = app.container.read(selectedChatIdProvider.notifier);
      selection.select(chat.state.id);
      app.container.read(voiceSeatProvider.notifier).open(chat.state.id);
      await waitFor(() => app.voice.session != null, what: "the session");

      selection.select(null);
      await waitFor(() => app.voice.session!.disposed, what: "it to end");
      expect(seat(), isNull);
    });
  });

  // A `VoiceSession` is the microphone and a worker isolate, and the device has
  // one of each — so a second session starting has to take them off the first.
  test("starting a session shuts whichever one was already running", () async {
    final first = await startVoice();
    final firstSession = app.voice.session!;

    await startNewVoiceChat();

    expect(firstSession.disposed, isTrue);
    expect(voiceState(first).status, VoiceStatus.off);
    expect(app.voice.session, isNot(firstSession));
  });

  test("starting a session ends one still loading", () async {
    await app.pickVoiceModels();
    final loading = app.voice.loading = Completer<void>();
    addTearDown(() {
      if (!loading.isCompleted) loading.complete();
    });
    const key = "loading";
    final first = voiceOf(key).start();
    await app.voice.asked.future;

    app.voice.loading = null;
    await startNewVoiceChat();
    final running = app.voice.session!;
    expect(voiceState(key).status, VoiceStatus.off);

    loading.complete();
    await first;
    expect(voiceState(key).status, VoiceStatus.off);
    expect(app.voice.session, isNot(running), reason: "it did load, late");
    await waitFor(
      () => app.voice.session!.disposed,
      what: "the late session to be let go",
    );
    expect(running.disposed, isFalse);
    expect(running.listening, isTrue);
  });

  test("a message read aloud is not heard by the session", () async {
    final id = await startVoice();
    final session = app.voice.session!;
    final reader = app.container.read(readAloudProvider.notifier);

    await reader.toggle("m1", "Hello.");
    expect(session.listening, isFalse);
    expect(voiceState(id).paused, isFalse, reason: "nobody muted it");

    await reader.stop();
    expect(session.listening, isTrue);
  });

  group("a turn still running when the device is taken away", () {
    /// A session over a chat with a turn open on it — the backend is holding,
    /// the way a real one does while the model is still thinking.
    Future<String> startVoiceMidTurn() async {
      app.backend
        ..scriptedEvents = [const TextDelta("Half an ans")]
        ..hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      final id = await startVoice();
      app.voice.session!.hear("the first question");
      // For the reply to have said something, not just for the turn to be
      // running: `isRunning` is set before the stream is even listened to, so
      // waiting on it alone races the first delta.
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

      expect(app.container.read(chatControllerProvider(id)).isRunning, isFalse);
      // Out of the backend's list, which is what takes the notification away.
      expect(app.backend.runningTurns.value, isNot(contains(id)));
    });

    test("goes on where the next session is over the same chat", () async {
      final id = await startVoiceMidTurn();
      app.container.read(selectedChatIdProvider.notifier).select(id);

      app.container.read(voiceSeatProvider.notifier).open(id);
      final first = app.voice.session;
      await waitFor(() => app.voice.session != first, what: "the next session");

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

      expect(voiceState(id).status, VoiceStatus.thinking);
      expect(app.voice.session!.listening, isFalse);
    });

    test("is let go of before the session after the next opens", () async {
      await app.pickVoiceModels();
      final ids = [for (var i = 0; i < 3; i++) (await app.seedChat()).state.id];
      final seat = app.container.read(voiceSeatProvider.notifier)..open(ids[0]);
      await waitFor(() => app.voice.session != null, what: "the session");
      final first = app.voice.session!;
      final letGo = first.disposing = Completer<void>();
      addTearDown(() {
        if (!letGo.isCompleted) letGo.complete();
      });

      seat.open(ids[1]);
      await pumpEventQueue();
      seat.open(ids[2]);
      await pumpEventQueue();
      expect(app.voice.session, same(first));

      letGo.complete();
      await waitFor(() => app.voice.session != first, what: "the last session");
    });

    test("is interrupted with nothing left holding its session", () async {
      app.backend
        ..scriptedEvents = [const TextDelta("Half an ans")]
        ..hold = Completer<void>();
      await app.pickVoiceModels();
      final chat = await app.seedChat();
      final id = chat.state.id;
      app.container.read(selectedChatIdProvider.notifier).select(id);
      final seat = app.container.read(voiceSeatProvider.notifier)..open(id);
      await waitFor(() => app.voice.session != null, what: "the session");
      await waitFor(() => app.voice.session!.listening, what: "the microphone");
      final first = app.voice.session!..hear("the first question");
      await waitFor(
        () => app.container.read(chatControllerProvider(id)).isRunning,
        what: "the turn",
      );
      final letGo = first.disposing = Completer<void>();
      addTearDown(() {
        app.backend.hold?.complete();
        if (!letGo.isCompleted) letGo.complete();
      });

      app.container.read(selectedChatIdProvider.notifier).select(null);
      seat.open(null);
      // Its device slow to close, the session is disposed of first.
      await pumpEventQueue();
      letGo.complete();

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
    expect(voiceState(id).status, VoiceStatus.listening);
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
      await voiceOf(id).start();
      await pumpEventQueue();

      // Entering voice mode over a finished reply, or carrying on an interrupted
      // turn, must not read what is already there back from the top.
      expect(app.voice.session!.spoken, isEmpty);
    },
  );

  test("the process is held open while listening, and let go after", () async {
    final id = await startVoice();
    expect(app.work.listened, [true]);

    await voiceOf(id).stop();
    // Released, not merely abandoned: a hold nobody lets go of leaves the
    // notification up and the cached engine never evicted again.
    expect(app.work.listened, [true, false]);
  });

  test("the notification's Stop leaves voice mode and nothing else", () async {
    final id = await startVoice();

    app.work.stop(BackgroundJob.voice);
    await waitFor(
      () => voiceState(id).status == VoiceStatus.off,
      what: "voice mode to stop",
    );
    expect(app.voice.session!.disposed, isTrue);
  });

  test("hushing stops the speech without leaving voice mode", () async {
    final id = await startVoice();
    final voice = voiceOf(id);

    await voice.hush();

    expect(app.voice.session!.hushed, 1);
    expect(voiceState(id).status, isNot(VoiceStatus.off));
  });

  test("a failure mid-session says what it was", () async {
    final id = await startVoice();
    app.voice.session!.fail("the microphone was taken");
    await waitFor(
      () => voiceState(id).status == VoiceStatus.failed,
      what: "the failure",
    );

    expect(voiceState(id).error, contains("microphone was taken"));
    expect(app.voice.session!.disposed, isTrue);
  });

  test("leaving voice mode closes the session", () async {
    final id = await startVoice();
    final session = app.voice.session!;
    expect(session.disposed, isFalse);

    await voiceOf(id).stop();
    expect(session.disposed, isTrue);
    expect(voiceState(id).status, VoiceStatus.off);
  });

  test(
    "a model that will not load says so rather than opening silent",
    () async {
      app.voice.refusal = "Entoli was not allowed to use the microphone.";
      final id = await startVoice();

      final state = voiceState(id);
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
      ValueChanged<bool>? onTalk,
    }) => app.pump(
      tester,
      Scaffold(
        body: VoiceControls(
          state: state,
          onMute: () {},
          onTalk: onTalk ?? (_) {},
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

    testWidgets("touch to speak puts Talk where the microphone button was", (
      tester,
    ) async {
      final held = <bool>[];
      await pumpControls(
        tester,
        const VoiceViewState(
          status: VoiceStatus.listening,
          paused: true,
          pushToTalk: true,
        ),
        onTalk: held.add,
      );
      expect(find.text("Mute"), findsNothing);
      expect(find.text("Talk"), findsOneWidget);

      // Down and up rather than a tap: the microphone is open for as long as
      // the finger is on it.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byTooltip("Hold to talk")),
      );
      await tester.pump();
      expect(held, [true]);

      await gesture.up();
      await tester.pump();
      expect(held, [true, false]);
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
      final id = await startVoice();
      final voice = voiceOf(id);

      await voice.setPaused(true);
      expect(
        app.voice.session!.listening,
        isFalse,
        reason: "paused has to mean the device has stopped recording",
      );
      expect(voiceState(id).paused, isTrue);

      await voice.setPaused(false);
      expect(app.voice.session!.listening, isTrue);
      expect(voiceState(id).paused, isFalse);
    });

    test("shuts the microphone and nothing else: the reply goes on", () async {
      app.backend.scriptedEvents = [
        const TextDelta("A whole sentence. "),
        const DoneEvent(),
      ];
      final id = await startVoice();
      app.voice.session!.hear("say something");
      await waitFor(
        () => app.voice.session!.spoken.isNotEmpty,
        what: "the reply to start being read",
      );

      await voiceOf(id).setPaused(true);

      expect(
        app.voice.session!.hushed,
        0,
        reason: "mute is about what the phone hears, not what it is saying",
      );
      expect(voiceState(id).status, VoiceStatus.speaking);
    });
  });

  group("touch to speak", () {
    Future<void> turnOn() => app.container
        .read(appSettingsProvider.notifier)
        .setVoicePushToTalk(true);

    test("a session opens with the microphone shut", () async {
      await turnOn();
      final id = await startVoice();

      expect(app.voice.session!.listening, isFalse);
      final view = voiceState(id);
      expect(view.paused, isTrue);
      expect(view.pushToTalk, isTrue);
      expect(view.word.english, "Ready", reason: "nobody paused it");
    });

    test("holding opens the microphone and stops the reply", () async {
      app.backend.scriptedEvents = [
        const TextDelta("A long answer. "),
        const DoneEvent(),
      ];
      await turnOn();
      final id = await startVoice();
      final voice = voiceOf(id);

      // Held once to say something, which is the only way in with the
      // microphone shut.
      await voice.talk(true);
      app.voice.session!.hear("go on then");
      await waitFor(
        () => app.voice.session!.spoken.isNotEmpty,
        what: "the reply to start being read",
      );

      await voice.talk(true);
      expect(
        app.voice.session!.hushed,
        greaterThan(0),
        reason: "whoever holds the button down is about to talk over it",
      );
      expect(app.voice.session!.listening, isTrue);
    });

    test("holding stops a message being read aloud", () async {
      await turnOn();
      final id = await startVoice();
      final session = app.voice.session!;
      await app.container.read(readAloudProvider.notifier).toggle("m1", "Hi.");

      await voiceOf(id).talk(true);
      expect(app.container.read(readAloudProvider), isNull);
      expect(session.listening, isTrue);
    });

    test("releasing keeps the sentence it was held for", () async {
      await turnOn();
      final id = await startVoice();
      final voice = voiceOf(id);

      await voice.talk(true);
      await voice.talk(false);

      expect(app.voice.session!.listening, isFalse);
      expect(app.voice.session!.finished, 1);
      expect(voiceState(id).paused, isTrue);
    });

    test(
      "turning it off under a running session opens the microphone",
      () async {
        await turnOn();
        final id = await startVoice();
        expect(app.voice.session!.listening, isFalse);

        await app.container
            .read(appSettingsProvider.notifier)
            .setVoicePushToTalk(false);
        await waitFor(
          () => app.voice.session!.listening,
          what: "the microphone to open",
        );

        final view = voiceState(id);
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

    // Pressing it reads this rather than watching it, so an answer that is
    // only right once a disk scan has finished is one the first press gets
    // wrong. Read with nothing pumped, which is where that used to show.
    test("is ready to be pressed before anything has been drawn", () async {
      await app.pickVoiceModels();
      expect(app.container.read(voiceReadyProvider), isTrue);
    });
  });

  testWidgets(
    "with no models picked the dock says so rather than opening silent",
    (tester) async {
      final chat = await io(tester, app.seedChat);
      await pumpDock(tester, chat.state.id);
      await tester.pump();

      expect(find.textContaining("Settings"), findsOneWidget);
    },
  );
}
