import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_app/ui/assistant/incoming_assistant.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/needs_setup_bar.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/voice/voice_dock.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  // The wrapper over something standing in for the app, since what is under
  // test is a chat opened over whatever was on screen. [settle] is off where
  // the launch opens voice mode: the voiceprint never comes to rest.
  Future<void> start(
    WidgetTester tester, {
    bool settle = true,
    Widget under = const Scaffold(body: Text("whatever was up")),
  }) async {
    await app.pump(tester, IncomingAssistant(child: under), settle: settle);
    if (settle) await settleIo(tester);
  }

  /// The app started with [settings] written down and a launch waiting, which
  /// is the gesture that started the app. The order matters — the settings have
  /// to be on disk before the first frame reads them — so it is established
  /// once here rather than at each test.
  Future<void> launchWith(
    WidgetTester tester,
    AppSettings settings, {
    bool settle = true,
    Widget under = const Scaffold(body: Text("whatever was up")),
  }) async {
    await io(tester, () => app.seedSettings(settings));
    app.assistant.pending = true;
    await start(tester, settle: settle, under: under);
  }

  String? openedChat() => app.container.read(selectedChatIdProvider);
  String? openedProject() =>
      app.container.read(selectedProjectProvider).project;

  testWidgets("nothing opens when the gesture never happened", (tester) async {
    app = TestApp.create();
    await io(tester, app.openSomeChat);
    final was = openedChat();
    await start(tester);

    expect(openedChat(), was);
  });

  testWidgets("a launch waiting at startup opens the new-chat screen", (
    tester,
  ) async {
    app = TestApp.create();
    await io(tester, app.openSomeChat);
    app.assistant.pending = true;
    await start(tester);

    expect(openedChat(), isNull);
    expect(openedProject(), isNull);
  });

  testWidgets("a launch arriving while the app is up opens one too", (
    tester,
  ) async {
    app = TestApp.create();
    await start(tester);
    await io(tester, app.openSomeChat);

    app.assistant.launch();
    await settleIo(tester);

    expect(openedChat(), isNull);
  });

  // Nothing is written by the gesture itself: it says where the chat will go,
  // and the screen it lands on makes one when the first thing is said.
  testWidgets("the next chat goes to the project the setting names", (
    tester,
  ) async {
    app = TestApp.create();
    await io(tester, () => app.repo.createProject("research"));
    await launchWith(tester, AppSettings(assistantProject: "research"));

    expect(openedProject(), "research");
    expect(await io(tester, () => app.store.list()), isEmpty);
  });

  testWidgets(
    "a project that has since been deleted lands in the default one",
    (tester) async {
      app = TestApp.create();
      await launchWith(tester, AppSettings(assistantProject: "gone"));

      expect(openedProject(), isNull);
    },
  );

  // Nothing is made here either: the page opens on no chat, and the first word
  // is what creates one.
  testWidgets("the voice view opens voice mode with nothing to speak into yet", (
    tester,
  ) async {
    app = TestApp.create(voiceModels: voiceModelIds);
    // Both models picked in the same write as the view: two writes would race,
    // since one goes through the notifier and the other straight to the file.
    await launchWith(
      tester,
      AppSettings(
        voiceRecognitionModelId: voiceModelPair.recognition,
        voiceSpeechModelId: voiceModelPair.speech,
        assistantView: AssistantView.voice,
      ),
      settle: false,
      under: const ChatPage(),
    );

    await pumpUntil(tester, find.byType(VoiceDock));
    expect(openedChat(), isNull);
    // `runAsync` rather than `io`: the voiceprint never comes to rest, so the
    // settle `io` starts with would time out on it.
    expect(await tester.runAsync(() => app.repo.listChats()), isEmpty);
  });

  testWidgets("the voice view opens the screen of a project to set up", (
    tester,
  ) async {
    app = TestApp.create();
    await launchWith(
      tester,
      AppSettings(
        assistantView: AssistantView.voice,
        assistantProject: ByteRepairProject().dir,
      ),
      under: const ChatPage(),
    );

    expect(find.byType(NeedsSetupBar), findsOneWidget);
  });

  testWidgets("the voice view with no models offers the settings instead", (
    tester,
  ) async {
    app = TestApp.create();
    await launchWith(tester, AppSettings(assistantView: AssistantView.voice));

    expect(find.byType(VoiceDock), findsNothing);
    expect(find.text("Voice mode needs two models"), findsOneWidget);
  });
}
