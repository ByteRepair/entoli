import "dart:async";

import "package:entoli_core/view/theme.dart";
import "package:entoli_core/view/widgets/paper.dart";
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

class _Host extends StatefulWidget {
  const _Host({required this.steps});

  final List<TutorialStep> steps;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  TutorialOutcome? outcome;
  int taps = 0;

  Future<void> _start() async {
    final value = await showTutorial(context, steps: widget.steps);
    if (mounted) setState(() => outcome = value);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(onPressed: _start, child: const Text("Start")),
              TextButton(
                onPressed: () => setState(() => taps++),
                child: const Text("Under"),
              ),
            ],
          ),
        ),
        Positioned(
          left: 40,
          top: 60,
          child: TutorialAnchor(
            id: "target",
            child: const SizedBox(
              key: ValueKey("anchor-target"),
              width: 100,
              height: 40,
            ),
          ),
        ),
      ],
    ),
  );
}

TutorialStep _textStep(String id, String title, {String? anchor}) =>
    TutorialStep(
      id: id,
      title: title,
      anchor: anchor,
      content: (_) => Text("$title body"),
    );

List<TutorialStep> _twoSteps() => [
  _textStep("one", "First"),
  _textStep("two", "Second"),
];

void main() {
  Future<_HostState> start(
    WidgetTester tester,
    List<TutorialStep> steps,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: entoliTheme(Brightness.light),
        home: _Host(steps: steps),
      ),
    );
    await tester.tap(find.text("Start"));
    await tester.pumpAndSettle();
    return tester.state<_HostState>(find.byType(_Host));
  }

  Finder guide() => find.descendant(
    of: find.byType(TutorialGuide),
    matching: find.byType(Paper),
  );

  testWidgets("shows the step, dims the page and blocks it", (tester) async {
    final host = await start(tester, _twoSteps());

    expect(find.text("First"), findsOneWidget);
    expect(find.text("First body"), findsOneWidget);
    expect(
      tester
          .widgetList<ModalBarrier>(find.byType(ModalBarrier))
          .any(
            (barrier) =>
                barrier.color ==
                entoliTheme(
                  Brightness.light,
                ).colorScheme.scrim.withValues(alpha: 0.45),
          ),
      isTrue,
    );

    await tester.tapAt(tester.getCenter(find.text("Under")));
    await tester.pump();
    expect(host.taps, 0);
  });

  testWidgets("walks previous and next, finishing on the last step", (
    tester,
  ) async {
    final host = await start(tester, _twoSteps());

    TextButton previous() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, "Previous"));
    expect(previous().onPressed, isNull);

    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pumpAndSettle();
    expect(find.text("Second"), findsOneWidget);
    expect(previous().onPressed, isNotNull);

    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await tester.pumpAndSettle();
    expect(find.text("First"), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsNothing);
    expect(host.outcome, TutorialOutcome.finished);
    expect(TutorialSession.active, isFalse);
  });

  testWidgets("skipping asks first, and Cancel keeps the tutorial", (
    tester,
  ) async {
    final host = await start(tester, _twoSteps());

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(
      find.text("Are you sure you want to skip the tutorial?"),
      findsOneWidget,
    );
    expect(
      find.text("It's brief and shows how to use Entoli."),
      findsOneWidget,
    );
    final replay = find.text(
      "If you want to replay this go to Settings > Welcome > Take the "
      "Welcome Tour",
    );
    expect(replay, findsOneWidget);
    expect(tester.widget<Text>(replay).style?.fontWeight, FontWeight.bold);

    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsOneWidget);
    expect(host.outcome, isNull);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Skip"));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsNothing);
    expect(host.outcome, TutorialOutcome.skipped);
  });

  testWidgets("Escape does not leave the tutorial", (tester) async {
    await start(tester, _twoSteps());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsOneWidget);
  });

  testWidgets("the window anchors below its target", (tester) async {
    await start(tester, [
      TutorialStep.markdown(
        id: "markdown",
        title: "Markdown",
        anchor: "target",
        markdown: "Some **markdown** content.",
      ),
    ]);

    final anchor = tester.getRect(find.byKey(const ValueKey("anchor-target")));
    final window = tester.getRect(guide());
    expect(window.top, anchor.bottom + 16);
    expect(window.left, 16);
    expect(find.byType(TutorialMarkdown), findsOneWidget);
    expect(find.textContaining("markdown", findRichText: true), findsWidgets);
  });

  testWidgets("the window goes above a target with no room below", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: entoliTheme(Brightness.light),
        home: const Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 40,
                top: 330,
                child: TutorialAnchor(
                  id: "low",
                  child: SizedBox(
                    key: ValueKey("anchor-low"),
                    width: 100,
                    height: 40,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final context = tester.element(find.byKey(const ValueKey("anchor-low")));
    unawaited(
      showTutorial(context, steps: [_textStep("low", "Low", anchor: "low")]),
    );
    await tester.pumpAndSettle();

    final anchor = tester.getRect(find.byKey(const ValueKey("anchor-low")));
    final window = tester.getRect(guide());
    expect(window.bottom, anchor.top - 16);
  });

  testWidgets("a step with no anchor centres the window", (tester) async {
    await start(tester, [_textStep("centred", "Centred")]);

    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final window = tester.getRect(guide());
    expect(window.center.dx, closeTo(size.width / 2, 1));
    expect(window.center.dy, closeTo(size.height / 2, 1));
  });

  testWidgets("the session is active while the tutorial is up", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: entoliTheme(Brightness.light),
        home: _Host(steps: _twoSteps()),
      ),
    );
    expect(TutorialSession.active, isFalse);

    await tester.tap(find.text("Start"));
    await tester.pump();
    expect(TutorialSession.active, isTrue);

    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pumpAndSettle();
    expect(TutorialSession.active, isFalse);
  });
}
