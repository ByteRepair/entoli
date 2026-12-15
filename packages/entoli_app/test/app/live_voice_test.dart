import "dart:async";

import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/selection.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/hand_off.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;

import "../harness.dart";
import "../live_service.dart";

void main() {
  late TestApp app;
  late LiveService service;
  late ProviderSubscription<VoiceViewState> page;
  late VoiceController voice;

  setUp(() async {
    app = TestApp.create();
    service = await app.pickSpeechToSpeechModel();
  });
  tearDown(() => app.dispose());

  /// The page open on [chat], and the call placed.
  Future<void> open(String? chat) async {
    final provider = voiceControllerProvider(chat);
    page = app.container.listen(provider, (_, _) {});
    voice = app.container.read(provider.notifier);
    await voice.start();
  }

  ChatViewState view(String id) =>
      app.container.read(chatControllerProvider(id));

  /// Over a chat that is loaded.
  Future<String> openOver(Chat chat) async {
    final id = chat.state.id;
    await waitFor(() => view(id).chat != null, what: "the chat to load");
    await open(id);
    return id;
  }

  /// A turn that stays open until the test lets it go.
  Completer<void> holdTurns() {
    final hold = app.backend.hold = Completer<void>();
    addTearDown(() {
      app.backend.hold = null;
      if (!hold.isCompleted) hold.complete();
    });
    return hold;
  }

  /// The turn held open says [text], and ends.
  Future<void> finishes(Completer<void> hold, String id, String text) async {
    app.backend.push(TextDelta(text));
    await waitFor(
      () => view(id).chat!.messages.last.plainText.contains(text),
      what: "the reply",
    );
    hold.complete();
  }

  Future<void> contextSaying(String text) => waitFor(
    () => service.context.any((c) => c.contains(text)),
    what: "the model told \"$text\"",
  );

  Future<void> answered(String handOff) => waitFor(
    () => service.results.containsKey(handOff),
    what: "the hand-off's answer",
  );

  test("starting opens a call with the model told of the chat", () async {
    final chat = await app.seedChat();
    await app.writeChat(
      chat.copyWith(
        messages: [
          Message(
            id: "u",
            role: MessageRole.user,
            createdAt: DateTime(2026),
            parts: const [MessagePart.text(text: "rename the parser")],
          ),
          Message(
            id: "a",
            role: MessageRole.assistant,
            createdAt: DateTime(2026),
            author: "@athena",
            parts: const [MessagePart.text(text: "It is renamed.")],
          ),
        ],
      ),
    );
    app.config.fs
        .file("${app.config.projectWorkspaceDir()}/notes.md")
        .writeAsStringSync("");

    await openOver(chat);

    expect(page.read().status, VoiceStatus.listening);
    expect(service.call.microphone, isTrue);
    expect(service.made!.body, contains("rename the parser"));
    expect(service.made!.body, contains("It is renamed."));
    expect(service.made!.body, contains("notes.md"));
    expect(app.voice.session, isNull);
  });

  test("a call that cannot be made is said, and lets the device go", () async {
    service.answer = () => http.Response("no such model", 404);
    await open((await app.seedChat()).state.id);

    expect(page.read().status, VoiceStatus.failed);
    expect(service.call.closed, isTrue);
    expect(app.container.read(runningVoiceProvider), isNull);
  });

  test("a hand-off starts a turn, and its answer comes back", () async {
    app.backend.scriptedEvents = const [TextDelta("Two files."), DoneEvent()];
    final id = await openOver(await app.seedChat());
    service.userSays("what is in here");
    final handOff = service.handsOff("List the files in the workspace.");
    await answered(handOff);

    expect(service.results[handOff], contains("Two files."));
    expect(service.asked, 1);
    final said = app.backend.prompts.single.prompt;
    expect(said.plainText, "List the files in the workspace.");
    expect(said.spoken, isTrue);
    expect(said.relayed, "User: what is in here");
    expect(view(id).isRunning, isFalse);
  });

  test("a hand-off during a turn steers it, and is answered at once", () async {
    final hold = holdTurns();
    app.backend.scriptedEvents = const [TextDelta("Looking.")];
    final id = await openOver(await app.seedChat());
    final first = service.handsOff("Look at the tests.");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    final second = service.handsOff("Only the failing ones.");
    await answered(second);
    await waitFor(() => view(id).steering.isNotEmpty, what: "the steer");
    expect(view(id).steering.single.plainText, "Only the failing ones.");
    expect(service.results, isNot(contains(first)));

    app.backend.deliverSteers();
    await waitFor(() => view(id).steering.isEmpty, what: "the steer read");
    await finishes(hold, id, "One fails.");
    await answered(first);
    expect(service.results[first], contains("One fails."));
    expect(app.backend.prompts, hasLength(1));
  });

  test("an approval and a question are told of as they park", () async {
    holdTurns();
    app.backend.scriptedEvents = const [];
    await openOver(await app.seedChat());
    service.handsOff("Clean the build.");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    app.backend.push(
      const ApprovalRequestEvent(
        ToolApproval(
          id: "ap",
          toolName: "bash",
          argumentsText: "flutter clean",
        ),
      ),
    );
    await contextSaying("flutter clean");
    app.backend.push(
      const QuestionRequestEvent(
        AskRequest(
          id: "q",
          questions: [
            AskQuestion(
              question: "Keep the cache?",
              options: [AskOption(label: "Yes")],
            ),
          ],
        ),
      ),
    );
    await contextSaying("Keep the cache?");
    expect(
      service.context.where((c) => c.contains("flutter clean")),
      hasLength(1),
    );
  });

  test("speaking over a reply cuts it and leaves the turn running", () async {
    holdTurns();
    app.backend.scriptedEvents = const [TextDelta("Looking.")];
    final id = await openOver(await app.seedChat());
    service.handsOff("Look at the tests.");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    service.replyStarts();
    await waitFor(
      () => page.read().status == VoiceStatus.speaking,
      what: "the reply",
    );
    expect(service.call.speaker, isTrue);

    service.userStarts();
    await waitFor(() => !service.call.speaker, what: "the speaker to shut");
    service.replyEnds(status: "cancelled");
    await waitFor(
      () => page.read().status == VoiceStatus.thinking,
      what: "the reply over",
    );
    expect(service.call.speaker, isTrue);
    expect(view(id).isRunning, isTrue);
  });

  test("Stop cuts the reply, and Mute shuts the microphone alone", () async {
    await openOver(await app.seedChat());
    service.replyStarts();
    await waitFor(
      () => page.read().status == VoiceStatus.speaking,
      what: "the reply",
    );
    await voice.setPaused(true);
    expect(service.call.microphone, isFalse);
    expect(service.call.speaker, isTrue);

    await voice.hush();
    expect(service.call.speaker, isFalse);
    expect(service.count("response.cancel"), 1);
    expect(page.read().isOn, isTrue);
  });

  test("with Touch to speak the microphone waits for the button", () async {
    await app.container
        .read(appSettingsProvider.notifier)
        .setVoicePushToTalk(true);
    await openOver(await app.seedChat());
    expect(service.call.microphone, isFalse);
    await voice.talk(true);
    expect(service.call.microphone, isTrue);
    await voice.talk(false);
    expect(service.call.microphone, isFalse);
  });

  test("what is typed meanwhile takes the spoken answer's place", () async {
    final hold = holdTurns();
    app.backend.scriptedEvents = const [TextDelta("Looking.")];
    final id = await openOver(await app.seedChat());
    final handOff = service.handsOff("Look at the tests.");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    await app.container
        .read(chatControllerProvider(id).notifier)
        .send("forget that, look at the docs");
    await answered(handOff);
    expect(service.results[handOff], isNot(contains("Looking.")));

    app.backend.deliverSteers();
    await finishes(hold, id, "The docs are fine.");
    await contextSaying("The docs are fine.");
    expect(service.asked, 0);
  });

  test("both sides' captions are kept in order, and reload", () async {
    final id = await openOver(await app.seedChat());
    // Written down after the answer to it has been.
    final item = service.userStarts();
    service.replies("Hello. What shall we do?");
    service.heard(item, "hello");
    await waitFor(
      () =>
          Caption.of(view(id).chat!)[null]?.length == 2 &&
          page.read().captions!.value.isEmpty,
      what: "the captions",
    );

    final read = await app.repo.openChat(id);
    expect(Caption.of(read)[null]!.map((c) => (c.speaker, c.text)), [
      (LiveSpeaker.user, "hello"),
      (LiveSpeaker.assistant, "Hello. What shall we do?"),
    ]);
    expect(read.messages, isEmpty);
  });

  testWidgets("a chat only spoken in shows what was said", (tester) async {
    final chat = await io(tester, app.seedChat);
    final id = chat.state.id;
    final hosted = app.container.read(chatControllerProvider(id).notifier);
    await io(
      tester,
      () => hosted.keepCaption(
        Caption(
          id: "c",
          speaker: LiveSpeaker.user,
          text: "good morning",
          at: DateTime(2026),
        ),
      ),
    );
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await app.pump(tester, const ChatPage());
    await pumpUntil(tester, find.text("good morning"));
  });

  test("the user's first words make the chat, not the greeting", () async {
    await open(null);
    service.replies("Hi.");
    await waitFor(
      () => page.read().captions!.value.isNotEmpty,
      what: "the greeting",
    );
    expect(page.read().chatId, isNull);

    service.userSays("hello");
    await waitFor(() => page.read().chatId != null, what: "the chat");
    final id = page.read().chatId!;
    await waitFor(
      () => switch (view(id).chat) {
        final chat? => Caption.of(chat)[null]?.length == 2,
        null => false,
      },
      what: "the captions",
    );
  });

  test("a chat that cannot be made ends the call", () async {
    await open(null);
    final chats = app.config.fs.directory(app.config.chatsDir());
    if (chats.existsSync()) chats.deleteSync(recursive: true);
    app.config.fs.file(chats.path).createSync(recursive: true);
    service.userSays("hello");
    await waitFor(
      () => page.read().status == VoiceStatus.failed,
      what: "the failure",
    );
    expect(service.call.closed, isTrue);
  });

  test("a call that ends by itself says so, and Done closes one", () async {
    await openOver(await app.seedChat());
    await service.call.drop();
    await waitFor(
      () => page.read().status == VoiceStatus.failed,
      what: "the call over",
    );
    expect(page.read().error, isNotEmpty);
    expect(app.container.read(runningVoiceProvider), isNull);

    await voice.start();
    expect(page.read().status, VoiceStatus.listening);
    await voice.stop();
    expect(service.call.closed, isTrue);
    expect(page.read().status, VoiceStatus.off);
  });

  test("a hand-off keeps the start of the request and the end of the talk", () {
    final at = DateTime(2026);
    final handOff = HandOff("start ${"x" * HandOff.maxRequest} end", [
      for (final text in ["first ${"y" * HandOff.maxTalk}", "last"])
        Caption(id: text, speaker: LiveSpeaker.user, text: text, at: at),
    ]);
    expect(handOff.request, startsWith("start"));
    expect(handOff.request, isNot(contains("end")));
    expect(handOff.talk, endsWith("User: last"));
    expect(handOff.talk, isNot(contains("first")));
  });
}
