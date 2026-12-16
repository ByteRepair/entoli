import "package:entoli_app/app/composer.dart";
import "package:entoli_app/app/new_chat_session.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/widgets/completion_field.dart";
import "package:entoli_core/model/l10n/translation.dart" show Verbatim;
import "package:entoli_core/model/models.dart" show modelOff;
import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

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

  Future<void> pump(WidgetTester tester) async {
    await io(tester, app.pickVoiceModels);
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

  testWidgets("the + gives its width to the field while dictating", (
    tester,
  ) async {
    useWindow(tester, const Size(375, 812));
    await pump(tester);
    final plus = find.byType(PopupMenuButton<ComposerAction>);
    final left = tester.getTopLeft(plus).dx;
    expect(tester.getTopLeft(find.byType(TextField)).dx, greaterThan(left));

    await press(tester, "Dictate");
    expect(plus, findsNothing);
    expect(tester.getTopLeft(find.byType(TextField)).dx, left);

    await io(tester, model.dictation!.cancel);
    await settleIo(tester);
    expect(plus, findsOneWidget);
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
    app.voice.session!.fail(const Verbatim("The microphone was taken."));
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

  testWidgets("with recognition off it offers the settings", (tester) async {
    await pump(tester);
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .setVoiceModel(voiceRecognitionSlot, modelOff),
    );
    await tester.pump();
    await press(tester, "Dictate");
    expect(find.text("Dictation is not set up"), findsOneWidget);
    expect(app.voice.session, isNull);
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
}
