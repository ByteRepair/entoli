import "dart:async";

import "package:entoli_app/app/composer.dart";
import "package:entoli_app/app/new_chat_session.dart";
import "package:entoli_app/app/read_aloud.dart";
import "package:entoli_app/app/voice/dictation.dart";
import "package:entoli_app/app/voice/running_voice.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/widgets/completion_field.dart";
import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

class _Holder implements MicrophoneHolder {
  @override
  Future<void> handOver() async {}
}

void main() {
  late TestApp app;
  late ComposerModel model;
  final sent = <String>[];

  setUp(() {
    app = TestApp.create(voiceModels: voiceModelIds);
    // Held for the test, as the page showing it would.
    app.container.listen(newChatSessionProvider, (_, _) {});
    model = app.container.read(newChatSessionProvider).composer;
    sent.clear();
  });
  tearDown(() => app.dispose());

  Future<void> pump(WidgetTester tester, {bool picked = true}) async {
    if (picked) await io(tester, app.pickVoiceModels);
    await app.pump(
      tester,
      Scaffold(
        body: Composer(
          model: model,
          binding: ComposerBinding(
            agentSpeaking: false,
            onSend: (text, _) => sent.add(text),
            onVoice: () {},
          ),
        ),
      ),
    );
  }

  Future<void> press(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await settleIo(tester);
  }

  bool editable(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).enabled!;

  testWidgets("what is said lands in a field nobody can type in", (
    tester,
  ) async {
    await pump(tester);
    await press(tester, "Dictate");
    final session = app.voice.session!;
    expect(session.listening, isTrue);
    expect(app.voice.speakingWith, isNull, reason: "it only listens");
    expect(editable(tester), isFalse);

    session.hear("Fix the build.");
    session.hear("Then push it.");
    await settleIo(tester);
    expect(model.field.text, "Fix the build. Then push it.");
    expect(sent, isEmpty);

    await press(tester, "Stop dictating");
    expect(session.listening, isFalse);
    expect(editable(tester), isTrue);
    expect(find.byTooltip("Dictate"), findsOneWidget);

    // What was said before the X, however many sentences that is.
    session.hear("Thanks.");
    session.hear("Bye.");
    session.hearOut();
    await settleIo(tester);
    expect(model.field.text, "Fix the build. Then push it. Thanks. Bye.");
    expect(session.disposed, isTrue);
    expect(app.container.read(runningVoiceProvider), isNull);
  });

  testWidgets("the X stays where the microphone was as words land", (
    tester,
  ) async {
    await pump(tester);
    final microphone = tester.getCenter(find.byTooltip("Dictate"));
    final voice = tester.getCenter(find.byTooltip("Voice mode"));
    expect(microphone.dx, lessThan(voice.dx));

    await press(tester, "Dictate");
    final voiceButton = find.widgetWithIcon(IconButton, Icons.graphic_eq);
    expect(tester.widget<IconButton>(voiceButton).onPressed, isNull);
    app.voice.session!.hear("Fix it.");
    await settleIo(tester);
    expect(tester.getCenter(find.byTooltip("Stop dictating")), microphone);

    await io(tester, model.dictation!.cancel);
    await settleIo(tester);
    expect(find.byTooltip("Voice mode"), findsNothing);
  });

  testWidgets("sending ends it, and drops what was still being heard", (
    tester,
  ) async {
    await pump(tester);
    await press(tester, "Dictate");
    final session = app.voice.session!..hear("Fix the build.");
    await settleIo(tester);

    await tester.tap(find.byIcon(Icons.send));
    await settleIo(tester);
    expect(sent, ["Fix the build."]);
    expect(session.disposed, isTrue);
    expect(model.field.text, isEmpty);
    expect(editable(tester), isTrue);
  });

  testWidgets("a microphone that fails says so and gives the field back", (
    tester,
  ) async {
    await pump(tester);
    await press(tester, "Dictate");
    app.voice.session!.fail("The microphone was taken.");
    await settleIo(tester);
    expect(find.text("The microphone was taken."), findsOneWidget);
    expect(editable(tester), isTrue);
  });

  testWidgets("the microphone goes with the composer", (tester) async {
    await pump(tester);
    await press(tester, "Dictate");
    final session = app.voice.session!;
    await app.pump(tester, const Scaffold());
    expect(session.listening, isFalse);
    await io(tester, model.dictation!.cancel);
  });

  testWidgets("with no model picked it offers the settings", (tester) async {
    await pump(tester, picked: false);
    await press(tester, "Dictate");
    expect(find.text("Dictation is not set up"), findsOneWidget);
    expect(app.voice.session, isNull);
  });

  test("another session takes the microphone off it", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    await dictation.start();
    expect(dictation.state, isA<DictationListening>());

    await app.container.read(runningVoiceProvider.notifier).clear();
    expect(dictation.state, isA<DictationOff>());
    expect(app.voice.session!.disposed, isTrue);
  });

  test("stopped while it opens, it opens nothing", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    final loading = app.voice.loading = Completer();
    final starting = dictation.start();
    await app.voice.asked.future;
    await dictation.stop();
    loading.complete();
    await starting;
    expect(app.voice.session!.listening, isFalse);
    expect(app.voice.session!.disposed, isTrue);
    expect(app.container.read(runningVoiceProvider), isNull);
  });

  test("another session takes the microphone while it opens", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    final loading = app.voice.loading = Completer();
    final starting = dictation.start();
    await app.voice.asked.future;

    final running = app.container.read(runningVoiceProvider.notifier);
    await running.clear();
    final other = _Holder();
    running.claim(other);
    loading.complete();
    await starting;
    expect(dictation.isOn, isFalse);
    expect(app.voice.session!.disposed, isTrue);
    expect(app.container.read(runningVoiceProvider), other);
  });

  test("a message read aloud shuts the microphone", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    await dictation.start();
    final session = app.voice.session!;
    await app.container.read(readAloudProvider.notifier).toggle("m", "Hi.");
    expect(dictation.isOn, isFalse);
    expect(session.listening, isFalse);
  });

  testWidgets("a menu left open offers nothing while dictating", (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), "/");
    await settleIo(tester);
    Unfold menu() => tester.widget(
      find.descendant(
        of: find.byType(CompletionField),
        matching: find.byType(Unfold),
      ),
    );
    expect(menu().open, isTrue);

    await press(tester, "Dictate");
    expect(menu().open, isFalse);
    await io(tester, model.dictation!.cancel);
  });

  test("dictated words are spaced off what is either side", () {
    expect(dictationInserted("", null, "Hi."), (text: "Hi.", caret: 3));
    expect(dictationInserted("ab", 1, "Hi."), (text: "a Hi. b", caret: 6));
    expect(dictationInserted("a b", 1, "Hi."), (text: "a Hi. b", caret: 5));
  });
}
