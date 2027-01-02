import "package:entoli_app/app/read_aloud.dart";
import "package:entoli_app/app/read_aloud_playback.dart";
import "package:entoli_app/app/voice/voice_slots.dart" show readingPick;
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/imported_bar.dart";
import "package:entoli_app/ui/chat/widgets/read_aloud_bar.dart";
import "package:entoli_app/ui/chat/widgets/resume_bar.dart";
import "package:entoli_app/ui/chat/widgets/turn_surface.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// The wave itself, which is the bar's scrub bar.
Finder _wave() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is ReadAloudWavePainter,
);

ReadAloudWavePainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_wave()).painter! as ReadAloudWavePainter;

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create(voiceModels: voiceModelIds));
  tearDown(() => app.dispose());

  ReadAloudPlayback playback() => app.container.read(readAloudPlaybackProvider);

  /// The bar above a composer's slot, and nothing else.
  Future<void> show(WidgetTester tester, {bool settle = true}) => app.pump(
    tester,
    Scaffold(
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [const ReadAloudBar()],
      ),
    ),
    settle: settle,
  );

  /// Read [text] out as message [id], with the models that speak it picked.
  Future<void> read(
    WidgetTester tester,
    String text, {
    String id = "m1",
  }) async {
    await io(tester, () async {
      await app.pickVoiceModels();
      await app.container.read(readAloudProvider.notifier).toggle(id, text);
    });
  }

  testWidgets("a message being read has the bar; pause trades speed for stop", (
    tester,
  ) async {
    await show(tester);
    expect(_wave(), findsNothing);

    await read(tester, "One two. Three four.");
    await tester.pumpAndSettle();

    expect(_wave(), findsOneWidget);
    expect(find.byTooltip("Pause reading"), findsOneWidget);
    expect(find.byTooltip("Reading speed"), findsOneWidget);
    expect(find.text("Normal"), findsOneWidget);
    expect(_painter(tester).progress, 0);

    await tester.tap(find.byTooltip("Pause reading"));
    await tester.pumpAndSettle();

    expect(playback().paused, isTrue);
    expect(find.byTooltip("Resume reading"), findsOneWidget);
    expect(find.byTooltip("Stop reading"), findsOneWidget);
    expect(find.byTooltip("Reading speed"), findsNothing);
    expect(find.text("Normal"), findsNothing);

    await tester.tap(find.byTooltip("Stop reading"));
    await settleIo(tester);

    expect(app.container.read(readAloudProvider), isNull);
    expect(_wave(), findsNothing);
    expect(find.byTooltip("Resume reading"), findsNothing);
    expect(app.voice.session!.disposed, isTrue);
  });

  testWidgets("the wave is where reading has got to", (tester) async {
    await show(tester);
    await read(tester, "One two three four");
    await tester.pumpAndSettle();
    final session = app.voice.session!;

    session.progress.value = 0.5;
    await tester.pump();

    expect(playback().progress, 0.5);
    expect(_painter(tester).progress, 0.5);
  });

  testWidgets("a tap on the wave reads again from that word", (tester) async {
    await show(tester);
    await read(tester, "One two. Three four.");
    await tester.pumpAndSettle();
    final session = app.voice.session!..spoken.clear();

    final wave = tester.getRect(_wave());
    await tester.tapAt(Offset(wave.left + wave.width * 0.5, wave.center.dy));
    await tester.pumpAndSettle();

    expect(session.hushed, 1, reason: "what was being said is dropped");
    // Half of the message is the `h` of `Three`: the rest starts at that word.
    expect(session.spoken, ["Three four."]);
    expect(playback().progress, 9 / 20);
    expect(_painter(tester).progress, 9 / 20);
  });

  testWidgets("a drag shows where it will go and asks once, when let go", (
    tester,
  ) async {
    await show(tester);
    await read(tester, "One two. Three four.");
    await tester.pumpAndSettle();
    final session = app.voice.session!..spoken.clear();

    final wave = tester.getRect(_wave());
    final finger = await tester.startGesture(
      Offset(wave.left + wave.width * 0.2, wave.center.dy),
    );
    // Past the slop first, which is what turns the touch into a drag.
    await finger.moveBy(const Offset(30, 0));
    await finger.moveTo(Offset(wave.left + wave.width * 0.75, wave.center.dy));
    await tester.pump();

    expect(session.spoken, isEmpty, reason: "the finger is still down");
    expect(session.hushed, 0);
    expect(_painter(tester).progress, closeTo(0.75, 0.01));
    expect(playback().progress, 0, reason: "the reading has not moved yet");

    await finger.up();
    await tester.pumpAndSettle();

    expect(session.hushed, 1);
    expect(session.spoken, ["four."]);
    expect(playback().progress, 0.75);
  });

  testWidgets("the speed is one of three, and choosing one reads at it", (
    tester,
  ) async {
    await show(tester);
    await read(tester, "One two. Three four.");
    await tester.pumpAndSettle();
    final session = app.voice.session!..spoken.clear();

    await tester.tap(find.byTooltip("Reading speed"));
    await tester.pumpAndSettle();

    expect(find.byType(CheckedPopupMenuItem<ReadAloudSpeed>), findsNWidgets(3));
    expect(find.text("Slow"), findsOneWidget);
    expect(find.text("Fast"), findsOneWidget);

    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<ReadAloudSpeed>, "Fast"),
    );
    await tester.pumpAndSettle();

    expect(playback().speed, ReadAloudSpeed.fast);
    expect(session.rate, 1.5);
    expect(find.text("Fast"), findsOneWidget);
    expect(find.text("Normal"), findsNothing);
    // The engine's rate reaches only what comes next, so the rest is said again.
    expect(session.hushed, 1);
    expect(session.spoken, ["One two.", "Three four."]);
  });

  testWidgets("the preview in settings is read with no bar", (tester) async {
    await show(tester);

    await io(tester, () async {
      await app.pickVoiceModels();
      final pick = readingPick(app.container.read(resolvedSettingsProvider));
      expect(pick, isNotNull);
      await app.container
          .read(readAloudProvider.notifier)
          .toggle("preview", previewSpeech, sample: pick);
    });
    await tester.pumpAndSettle();

    expect(app.container.read(readAloudProvider), "preview");
    expect(_wave(), findsNothing);
    expect(find.byTooltip("Pause reading"), findsNothing);
    expect(app.voice.session!.spoken.join(" "), previewSpeech);
  });

  testWidgets(
    "the wave is the loudness of what was heard, where it was heard",
    (tester) async {
      await show(tester);
      await read(tester, "One two three four");
      await tester.pumpAndSettle();
      final session = app.voice.session!;
      expect(_painter(tester).heard.nonNulls, isEmpty);

      session.loudness.value = 0.9;
      session.progress.value = 0.1;
      await tester.pump();
      session.loudness.value = 0.2;
      session.progress.value = 0.3;
      await tester.pump();

      final heard = _painter(tester).heard;
      double at(double share) => heard[(share * heard.length).floor()]!;
      expect(at(0.1), 0.9);
      expect(at(0.3), 0.2);
      expect(heard.last, isNull, reason: "the end has not been heard yet");
      expect(_painter(tester).loudness, 0.2);

      final playing = _painter(tester);
      await tester.tap(find.byTooltip("Pause reading"));
      await tester.pump();
      // An engine going quiet as it pauses is not the wave changing.
      session.loudness.value = 0;
      await tester.pump();
      expect(
        _painter(tester).shouldRepaint(playing),
        isFalse,
        reason: "the wave holds still under a pause",
      );
    },
  );

  testWidgets("what has not been read stands out from the strip", (
    tester,
  ) async {
    await show(tester);
    await read(tester, "One two three four");
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(_wave())).colorScheme;
    final pending = _painter(tester).pending;
    final wash = scheme.surfaceContainerHighest;
    final [dim, bright] = [
      pending,
      wash,
    ].map((c) => c.computeLuminance()).toList()..sort();
    expect((bright + 0.05) / (dim + 0.05), greaterThan(2), reason: "contrast");
  });

  testWidgets("it sits under the offer to carry on, above the composer", (
    tester,
  ) async {
    final chat = await io(tester, () async {
      await app.pickVoiceModels();
      final chat = await app.repo.createChat(title: "at home");
      final full = chat.copyWith(
        messages: [
          Message(
            id: "m0",
            role: MessageRole.user,
            createdAt: DateTime(2026, 1, 1),
            parts: [const TextPart(text: "read this")],
          ),
          Message(
            id: "m1",
            role: MessageRole.assistant,
            createdAt: DateTime(2026, 1, 1, 0, 1),
            parts: [const TextPart(text: "One two. Three four.")],
          ),
        ],
      );
      // No turnEnd: the chat is offered to be carried on.
      await app.writeChat(full, finished: false);
      return full;
    });
    app.container.read(selectedChatIdProvider.notifier).select(chat.state.id);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);

    await read(tester, "One two. Three four.");
    await tester.pumpAndSettle();

    expect(find.byType(ResumeBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TurnSurface),
        matching: find.byType(ReadAloudBar),
      ),
      findsOneWidget,
    );
    final resume = tester.getRect(find.byType(ResumeBar));
    final bar = tester.getRect(find.byType(ReadAloudBar));
    expect(bar.top, greaterThanOrEqualTo(resume.bottom));
    expect(
      bar.bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(Composer)).top),
    );
  });

  testWidgets(
    "an imported chat has the bar over what stands in for the composer",
    (tester) async {
      final chat = await io(tester, () async {
        final chat = await app.seedChat(title: "shared");
        await app.writeChat(
          Chat(
            state: chat.state,
            messages: [
              Message(
                id: "m1",
                role: MessageRole.user,
                createdAt: DateTime(2026, 1, 1),
                parts: [const TextPart(text: "One two. Three four.")],
              ),
            ],
          ),
        );
        await app.repo.saveState(chat.state.copyWith(imported: true));
        return chat;
      });
      app.container.read(selectedChatIdProvider.notifier).select(chat.state.id);
      await app.pump(tester, const ChatPage(), settle: false);
      await pumpUntil(tester, find.byType(ImportedBar));
      await settleIo(tester);

      await read(tester, "One two. Three four.");
      await tester.pumpAndSettle();

      expect(find.byType(TurnSurface), findsNothing);
      expect(_wave(), findsOneWidget);
      expect(
        tester.getRect(find.byType(ReadAloudBar)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ImportedBar)).top),
      );
    },
  );
}
