import "dart:async";

import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../fake_talker.dart";
import "../fakes.dart";
import "../harness.dart";

/// A live conversation put together from a listener, a chat model and a
/// speaker, over a chat. What it shares with a speech-to-speech model's is
/// `live_voice_test.dart`'s.
void main() {
  late TestApp app;
  late FakeTalker talker;
  late ProviderSubscription<VoiceViewState> page;
  late VoiceController controller;
  late String id;

  setUp(() async {
    app = TestApp.create(voiceModels: voiceModelIds);
    talker = await app.pickConversationModel();
  });
  tearDown(() => app.dispose());

  Future<void> open({bool cancelsEcho = false}) async {
    app.voice.cancelsEcho = cancelsEcho;
    id = (await app.seedChat()).state.id;
    final provider = voiceControllerProvider(id);
    page = app.container.listen(provider, (_, _) {});
    controller = app.container.read(provider.notifier);
    await controller.start();
  }

  FakeVoiceSession session() => app.voice.session!;

  ChatViewState view() => app.container.read(chatControllerProvider(id));

  Future<void> status(VoiceStatus status) => waitFor(
    () => page.read().status == status,
    what: "${status.name}, not ${page.read().status.name}",
  );

  Future<void> asked(int times) => waitFor(
    () => talker.asked.length == times,
    what: "request $times of the model",
  );

  Completer<void> holdTurns() {
    final hold = app.backend.hold = Completer<void>();
    addTearDown(() {
      app.backend.hold = null;
      if (!hold.isCompleted) hold.complete();
    });
    return hold;
  }

  test("what is heard becomes a turn, and its answer is spoken", () async {
    app.backend.scriptedEvents = const [TextDelta("Two files."), DoneEvent()];
    await open();
    session().hear("what is in here");
    await asked(1);
    expect(talker.asked.last.last.text, endsWith("what is in here"));
    talker.handsOff("List the files in the workspace.");
    await asked(2);

    final said = app.backend.prompts.single.prompt;
    expect(said.plainText, "List the files in the workspace.");
    expect(said.relayed, "User: what is in here");
    expect(talker.asked.last.last.text, contains("Two files."));

    talker.says("There are two files here. That is all.");
    talker.ends();
    await status(VoiceStatus.speaking);
    await waitFor(() => session().spoken.length == 2, what: "both sentences");
    expect(session().spoken, ["There are two files here.", "That is all."]);
  });

  test("a hand-off during a turn steers it", () async {
    holdTurns();
    app.backend.scriptedEvents = const [TextDelta("Looking.")];
    await open();
    session().hear("look at the tests");
    await asked(1);
    talker.handsOff("Look at the tests.");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    session().hear("only the failing ones");
    await asked(2);
    talker.handsOff("Only the failing ones.");
    await waitFor(() => view().steering.isNotEmpty, what: "the steer");
    expect(view().steering.single.plainText, "Only the failing ones.");
    expect(app.backend.prompts, hasLength(1));
  });

  test("the microphone is shut for a reply alone, a turn running", () async {
    holdTurns();
    app.backend.scriptedEvents = const [TextDelta("Looking.")];
    await open();
    expect(session().listening, isTrue);
    session().hear("look at the tests");
    await asked(1);
    talker.says("I will have a look.");
    talker.handsOff("Look at the tests.");
    await status(VoiceStatus.speaking);
    expect(session().listening, isFalse);
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    session().fallSilent();
    await status(VoiceStatus.thinking);
    expect(session().listening, isTrue);
    expect(view().isRunning, isTrue);
  });

  test("a held Talk button keeps the microphone through a reply", () async {
    await app.container
        .read(appSettingsProvider.notifier)
        .setVoicePushToTalk(true);
    await open();
    await controller.talk(true);
    session().hear("hello");
    await asked(1);
    talker.says("Good morning to you. What");
    await status(VoiceStatus.speaking);
    expect(session().listening, isTrue);
  });

  test("with the echo cancelled a reply is spoken over", () async {
    await open(cancelsEcho: true);
    session().hear("hello");
    await asked(1);
    talker.says("Good morning to you. What");
    await status(VoiceStatus.speaking);
    expect(session().listening, isTrue);

    session().begin();
    await status(VoiceStatus.listening);
    expect(session().hushed, 1);
    expect(talker.dropped, isTrue);
  });

  test("without a conversation model the two take turns", () async {
    app.backend.scriptedEvents = const [TextDelta("Hi."), DoneEvent()];
    await app.container.read(appSettingsProvider.notifier).setVoiceConversation(
      (providerId: null, modelId: null),
    );
    await open(cancelsEcho: true);
    expect(session().canBeSpokenOver, isFalse, reason: "it asks for no call");
    session().hear("hello");
    await waitFor(() => session().spoken.isNotEmpty, what: "the reply");
    expect(app.backend.prompts.single.prompt.plainText, "hello");
    expect(talker.asked, isEmpty);
  });
}
