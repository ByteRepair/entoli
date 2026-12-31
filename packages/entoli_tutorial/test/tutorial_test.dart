import "dart:async";

import "package:entoli_core/view/theme.dart";
import "package:entoli_core/view/ui_hold.dart" show UiHold;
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
          child: Anchor(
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

TutorialStep _textStep(
  String id,
  String title, {
  List<String> anchors = const [],
  TutorialStepMode mode = TutorialStepMode.blocked,
  List<String> live = const [],
  TutorialSignal? passesOn,
  String? awaits,
  bool advance = false,
  void Function(BuildContext)? onShown,
  String? chapter,
}) => TutorialStep(
  id: id,
  title: title,
  anchors: anchors,
  mode: mode,
  live: live,
  passesOn: passesOn,
  awaits: awaits,
  advance: advance,
  onShown: onShown,
  chapter: chapter,
  content: (_) => Text("$title body"),
);

List<TutorialStep> _twoSteps() => [
  _textStep("one", "First"),
  _textStep("two", "Second"),
];

/// A page with a field to point at and a field the page keeps for itself.
class _FieldHost extends StatefulWidget {
  const _FieldHost({required this.steps, this.fieldRadius = 0});

  final List<TutorialStep> steps;
  final double fieldRadius;

  @override
  State<_FieldHost> createState() => _FieldHostState();
}

class _FieldHostState extends State<_FieldHost> {
  final focus = FocusNode();
  final other = FocusNode();
  final controller = TextEditingController();
  int taps = 0;

  @override
  void dispose() {
    focus.dispose();
    other.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> _start() => showTutorial(context, steps: widget.steps);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned(
          left: 40,
          top: 40,
          child: Anchor(
            id: "field",
            radius: widget.fieldRadius,
            child: SizedBox(
              width: 200,
              height: 40,
              child: TextField(
                key: const ValueKey("anchor-field"),
                focusNode: focus,
                controller: controller,
              ),
            ),
          ),
        ),
        Positioned(
          left: 40,
          bottom: 40,
          child: SizedBox(
            width: 200,
            height: 40,
            child: TextField(
              key: const ValueKey("page-field"),
              focusNode: other,
            ),
          ),
        ),
        Center(
          child: TextButton(onPressed: _start, child: const Text("Start")),
        ),
        Positioned(
          right: 20,
          bottom: 20,
          child: TextButton(
            onPressed: () => setState(() => taps++),
            child: const Text("Under"),
          ),
        ),
      ],
    ),
  );
}

/// A page with two anchored buttons and a third between them.
class _PairHost extends StatefulWidget {
  const _PairHost({required this.steps});

  final List<TutorialStep> steps;

  @override
  State<_PairHost> createState() => _PairHostState();
}

class _PairHostState extends State<_PairHost> {
  int left = 0;
  int middle = 0;
  int right = 0;

  Future<void> _start() => showTutorial(context, steps: widget.steps);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned(
          left: 20,
          top: 40,
          child: Anchor(
            id: "left",
            child: TextButton(
              key: const ValueKey("left"),
              onPressed: () => setState(() => left++),
              child: const Text("Left"),
            ),
          ),
        ),
        Positioned(
          left: 160,
          top: 40,
          child: TextButton(
            key: const ValueKey("middle"),
            onPressed: () => setState(() => middle++),
            child: const Text("Middle"),
          ),
        ),
        Positioned(
          right: 20,
          top: 40,
          child: Anchor(
            id: "right",
            child: TextButton(
              key: const ValueKey("right"),
              onPressed: () => setState(() => right++),
              child: const Text("Right"),
            ),
          ),
        ),
        Center(
          child: TextButton(onPressed: _start, child: const Text("Start")),
        ),
      ],
    ),
  );
}

/// A page with a button that brings an anchored widget on screen.
class _RevealHost extends StatefulWidget {
  const _RevealHost({required this.steps});

  final List<TutorialStep> steps;

  @override
  State<_RevealHost> createState() => _RevealHostState();
}

class _RevealHostState extends State<_RevealHost> {
  bool _revealed = false;

  void reveal() => setState(() => _revealed = true);

  Future<void> _start() => showTutorial(context, steps: widget.steps);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Center(
          child: TextButton(onPressed: _start, child: const Text("Start")),
        ),
        if (_revealed)
          const Positioned(
            left: 40,
            top: 40,
            child: Anchor(
              id: "later",
              child: SizedBox(key: ValueKey("later"), width: 100, height: 40),
            ),
          ),
      ],
    ),
  );
}

/// A page whose anchors run past the window, down a list that builds every
/// row, as a settings page's categories do.
class _ScrollHost extends StatefulWidget {
  const _ScrollHost({required this.steps});

  final List<TutorialStep> steps;

  @override
  State<_ScrollHost> createState() => _ScrollHostState();
}

class _ScrollHostState extends State<_ScrollHost> {
  bool _started = false;

  Future<void> _start() async {
    setState(() => _started = true);
    await showTutorial(context, steps: widget.steps);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned.fill(
          child: SingleChildScrollView(
            child: Column(
              children: [
                for (var row = 0; row < 20; row++)
                  SizedBox(
                    height: 60,
                    child: row == 19
                        ? const Anchor(
                            id: "far",
                            child: SizedBox(key: ValueKey("far")),
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
        if (!_started)
          Center(
            child: TextButton(onPressed: _start, child: const Text("Start")),
          ),
      ],
    ),
  );
}

/// A page with an anchor that moves when the page says so, as a composer
/// growing upwards while the user types.
class _MovingHost extends StatefulWidget {
  const _MovingHost({required this.steps});

  final List<TutorialStep> steps;

  @override
  State<_MovingHost> createState() => _MovingHostState();
}

class _MovingHostState extends State<_MovingHost> {
  bool _moved = false;
  int taps = 0;

  void move() => setState(() => _moved = true);

  Future<void> _start() => showTutorial(context, steps: widget.steps);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned(
          left: 40,
          top: _moved ? 240 : 40,
          child: Anchor(
            id: "target",
            radius: 10,
            child: SizedBox(
              width: 120,
              height: 48,
              child: TextButton(
                onPressed: () => setState(() => taps++),
                child: const Text("Under"),
              ),
            ),
          ),
        ),
        Center(
          child: TextButton(onPressed: _start, child: const Text("Start")),
        ),
      ],
    ),
  );
}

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

  /// The guide's forward button: Next, or Finish on the last step.
  Finder forward() => find.descendant(
    of: find.byType(TutorialGuide),
    matching: find.byType(FilledButton),
  );

  FilledButton next(WidgetTester tester) =>
      tester.widget<FilledButton>(forward());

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
    expect(find.widgetWithText(FilledButton, "Next"), findsOneWidget);

    await tester.tap(forward());
    await tester.pumpAndSettle();
    expect(find.text("Second"), findsOneWidget);
    expect(previous().onPressed, isNotNull);
    // The last step's forward button ends the tutorial.
    expect(find.widgetWithText(FilledButton, "Finish"), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await tester.pumpAndSettle();
    expect(find.text("First"), findsOneWidget);

    await tester.tap(forward());
    await tester.pumpAndSettle();
    await tester.tap(forward());
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsNothing);
    expect(host.outcome, TutorialOutcome.finished);
    expect(UiHold.held, isFalse);
  });

  testWidgets("steps of one chapter count as one step", (tester) async {
    await start(tester, [
      _textStep("one", "First"),
      _textStep("two", "Second", chapter: "pair"),
      _textStep("three", "Third", chapter: "pair"),
      _textStep("four", "Fourth"),
    ]);
    expect(find.text("Step 1 of 3"), findsOneWidget);

    for (final shown in ["Step 2 of 3", "Step 2 of 3", "Step 3 of 3"]) {
      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
    }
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
        anchors: const ["target"],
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
                child: Anchor(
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
      showTutorial(
        context,
        steps: [
          _textStep("low", "Low", anchors: const ["low"]),
        ],
      ),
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
    expect(UiHold.held, isFalse);

    await tester.tap(find.text("Start"));
    await tester.pump();
    expect(UiHold.held, isTrue);

    await tester.pumpAndSettle();
    await tester.tap(forward());
    await tester.pumpAndSettle();
    await tester.tap(forward());
    await tester.pumpAndSettle();
    expect(UiHold.held, isFalse);
  });

  group("an interactive step", () {
    Future<_FieldHostState> start(
      WidgetTester tester,
      List<TutorialStep> steps,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _FieldHost(steps: steps),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      return tester.state<_FieldHostState>(find.byType(_FieldHost));
    }

    Finder field() => find.byKey(const ValueKey("anchor-field"));

    List<TutorialStep> one({required TutorialStepMode mode}) => [
      _textStep("field", "Field", anchors: const ["field"], mode: mode),
    ];

    testWidgets("leaves its anchor live and still blocks the rest", (
      tester,
    ) async {
      final host = await start(tester, one(mode: TutorialStepMode.interactive));

      // The guide is the barrier here, with a hole where the anchor is.
      expect(
        find.descendant(
          of: find.byType(TutorialGuide),
          matching: find.byType(ModalBarrier),
        ),
        findsNothing,
      );

      await tester.tapAt(tester.getCenter(field()));
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);

      tester.testTextInput.enterText("hello");
      await tester.pump();
      expect(host.controller.text, "hello");

      await tester.tapAt(tester.getCenter(find.text("Under")));
      await tester.pump();
      expect(host.taps, 0);
    });

    testWidgets("a tap away from the anchor leaves the field alone", (
      tester,
    ) async {
      final host = await start(tester, one(mode: TutorialStepMode.interactive));

      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);
      expect(host.controller.text, isEmpty);
    });

    testWidgets("is blocked when the step is not interactive", (tester) async {
      final host = await start(tester, one(mode: TutorialStepMode.blocked));

      await tester.tapAt(tester.getCenter(field()));
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);

      await tester.tapAt(tester.getCenter(find.text("Under")));
      await tester.pump();
      expect(host.taps, 0);
    });

    testWidgets("a highlighted step shows its anchor but keeps it shut", (
      tester,
    ) async {
      final host = await start(tester, one(mode: TutorialStepMode.highlighted));

      // The hole is painted by the scrim rather than a plain barrier, so the
      // anchor shows undimmed…
      final dim = entoliTheme(
        Brightness.light,
      ).colorScheme.scrim.withValues(alpha: 0.45);
      expect(
        tester
            .widgetList<ModalBarrier>(find.byType(ModalBarrier))
            .where((barrier) => barrier.color == dim),
        isEmpty,
      );
      // …but neither it nor the page behind it takes a tap.
      await tester.tapAt(tester.getCenter(field()));
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);

      await tester.tapAt(tester.getCenter(find.text("Under")));
      await tester.pump();
      expect(host.taps, 0);
    });

    testWidgets("hands the focus on when the step turns", (tester) async {
      final host = await start(tester, [
        _textStep(
          "field",
          "Field",
          anchors: const ["field"],
          mode: TutorialStepMode.interactive,
        ),
        _textStep("done", "Done"),
      ]);

      await tester.tapAt(tester.getCenter(field()));
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);

      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.text("Done"), findsOneWidget);
      expect(host.focus.hasFocus, isFalse);
    });

    testWidgets("keeps the focus off the page", (tester) async {
      final host = await start(tester, [
        _textStep(
          "field",
          "Field",
          anchors: const ["field"],
          mode: TutorialStepMode.interactive,
        ),
      ]);

      // The anchor may take the focus, the page's own field may not.
      host.other.requestFocus();
      await tester.pump();
      expect(host.other.hasFocus, isFalse);

      host.focus.requestFocus();
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);
    });

    testWidgets("keeps the focus off the page on a step without one", (
      tester,
    ) async {
      final host = await start(tester, [_textStep("plain", "Plain")]);

      host.other.requestFocus();
      await tester.pump();
      expect(host.other.hasFocus, isFalse);

      host.focus.requestFocus();
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);
    });

    testWidgets("a rounded anchor is live inside its corners only", (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _FieldHost(
            steps: one(mode: TutorialStepMode.interactive),
            // Past half the 40-tall box, so the hole is a pill: its corners
            // are cut away.
            fieldRadius: 24,
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_FieldHostState>(find.byType(_FieldHost));

      final box = tester.getRect(field());
      await tester.tapAt(box.topLeft + const Offset(2, 2));
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);

      await tester.tapAt(box.center);
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);
    });

    testWidgets("keeps every anchor live and the gap between them shut", (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _PairHost(
            steps: [
              _textStep(
                "pair",
                "Pair",
                anchors: const ["left", "right"],
                mode: TutorialStepMode.interactive,
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_PairHostState>(find.byType(_PairHost));

      await tester.tapAt(tester.getCenter(find.byKey(const ValueKey("left"))));
      await tester.pump();
      expect(host.left, 1);

      await tester.tapAt(tester.getCenter(find.byKey(const ValueKey("right"))));
      await tester.pump();
      expect(host.right, 1);

      // Between the two anchors, so inside the box they make, but not in an
      // anchor of its own.
      await tester.tapAt(
        tester.getCenter(find.byKey(const ValueKey("middle"))),
      );
      await tester.pump();
      expect(host.middle, 0);
    });
  });

  group("a highlighted step with live anchors", () {
    List<TutorialStep> one(List<String> anchors, List<String> live) => [
      _textStep(
        "pair",
        "Pair",
        anchors: anchors,
        mode: TutorialStepMode.highlighted,
        live: live,
      ),
    ];

    testWidgets("leaves only the named anchor live", (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _PairHost(steps: one(const ["left", "right"], const ["right"])),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_PairHostState>(find.byType(_PairHost));

      await tester.tapAt(tester.getCenter(find.byKey(const ValueKey("left"))));
      await tester.pump();
      expect(host.left, 0);

      await tester.tapAt(tester.getCenter(find.byKey(const ValueKey("right"))));
      await tester.pump();
      expect(host.right, 1);

      await tester.tapAt(
        tester.getCenter(find.byKey(const ValueKey("middle"))),
      );
      await tester.pump();
      expect(host.middle, 0);
    });

    testWidgets("a live anchor is live inside its corners only", (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _FieldHost(
            steps: [
              _textStep(
                "field",
                "Field",
                anchors: const ["field"],
                mode: TutorialStepMode.highlighted,
                live: const ["field"],
              ),
            ],
            fieldRadius: 24,
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_FieldHostState>(find.byType(_FieldHost));

      final box = tester.getRect(find.byKey(const ValueKey("anchor-field")));
      await tester.tapAt(box.topLeft + const Offset(2, 2));
      await tester.pump();
      expect(host.focus.hasFocus, isFalse);

      await tester.tapAt(box.center);
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);
    });

    testWidgets("lets the focus into the live anchor only", (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _FieldHost(
            steps: [
              _textStep(
                "field",
                "Field",
                anchors: const ["field"],
                mode: TutorialStepMode.highlighted,
                live: const ["field"],
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_FieldHostState>(find.byType(_FieldHost));

      host.other.requestFocus();
      await tester.pump();
      expect(host.other.hasFocus, isFalse);

      host.focus.requestFocus();
      await tester.pump();
      expect(host.focus.hasFocus, isTrue);
    });
  });

  group("a step that waits on an anchor", () {
    testWidgets("Next opens when the anchor shows up", (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _RevealHost(
            steps: [_textStep("gate", "Gate", awaits: "later")],
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      expect(next(tester).onPressed, isNull);

      tester.state<_RevealHostState>(find.byType(_RevealHost)).reveal();
      await tester.pumpAndSettle();
      expect(next(tester).onPressed, isNotNull);
    });

    testWidgets("an anchor that never shows keeps Next shut", (tester) async {
      await start(tester, [_textStep("plain", "Plain", awaits: "missing")]);
      expect(next(tester).onPressed, isNull);
    });

    testWidgets("a step that moves on by itself turns when the anchor shows", (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _RevealHost(
            steps: [
              _textStep("gate", "Gate", awaits: "later", advance: true),
              _textStep("after", "After"),
            ],
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      expect(find.text("Gate"), findsOneWidget);

      tester.state<_RevealHostState>(find.byType(_RevealHost)).reveal();
      await tester.pumpAndSettle();
      expect(find.text("After"), findsOneWidget);
      expect(find.text("Gate"), findsNothing);
    });

    testWidgets("walking back to an open one does not turn it again", (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _RevealHost(
            steps: [
              _textStep("gate", "Gate", awaits: "later", advance: true),
              _textStep("after", "After"),
            ],
          ),
        ),
      );
      // Already on screen as the step comes up: nothing the user did.
      tester.state<_RevealHostState>(find.byType(_RevealHost)).reveal();
      await tester.pump();
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      expect(find.text("Gate"), findsOneWidget);
      expect(next(tester).onPressed, isNotNull);

      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.text("After"), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, "Previous"));
      await tester.pumpAndSettle();
      expect(find.text("Gate"), findsOneWidget);
      expect(find.text("After"), findsNothing);
    });
  });

  testWidgets("an anchor past the edge of its scrollable is scrolled to", (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: entoliTheme(Brightness.light),
        home: _ScrollHost(
          steps: [
            _textStep(
              "far",
              "Far",
              anchors: const ["far"],
              mode: TutorialStepMode.highlighted,
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text("Start"));
    await tester.pumpAndSettle();

    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final anchor = tester.getRect(find.byKey(const ValueKey("far")));
    expect(anchor.top, greaterThanOrEqualTo(0));
    expect(anchor.bottom, lessThanOrEqualTo(size.height));
    // And the window is beside it where it now is.
    expect(tester.getRect(guide()).bottom, anchor.top - 16);
  });

  testWidgets("one id on several anchors covers them all", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned(
                left: 20,
                top: 40,
                child: Anchor(
                  id: "group",
                  child: SizedBox(width: 60, height: 40),
                ),
              ),
              const Positioned(
                left: 20,
                top: 100,
                child: Anchor(
                  id: "group",
                  child: SizedBox(width: 60, height: 40),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(Anchors.boxOf("group")?.rect, const Rect.fromLTRB(20, 40, 80, 140));
  });

  testWidgets("a step's onShown runs as it comes up", (tester) async {
    var shown = 0;
    await start(tester, [
      _textStep("one", "First"),
      _textStep("two", "Second", onShown: (_) => shown++),
    ]);
    expect(shown, 0);

    await tester.tap(forward());
    await tester.pumpAndSettle();
    expect(shown, 1);

    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await tester.pumpAndSettle();
    await tester.tap(forward());
    await tester.pumpAndSettle();
    expect(shown, 2);
  });

  testWidgets("the guide stays above a route the app opens after it", (
    tester,
  ) async {
    var opened = 0;
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: entoliTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold(body: Center(child: Text("Page")));
          },
        ),
      ),
    );
    unawaited(showTutorial(page, steps: [_textStep("one", "First")]));
    await tester.pumpAndSettle();

    // What the composer's menu button does: a route over the page.
    unawaited(
      Navigator.of(page).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => opened++,
                child: const Text("Menu entry"),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(tester.getCenter(find.text("Menu entry")));
    await tester.pump();
    expect(opened, 0);
    expect(find.byType(TutorialGuide), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Skip"));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuide), findsNothing);

    await tester.tapAt(tester.getCenter(find.text("Menu entry")));
    await tester.pump();
    expect(opened, 1);
  });

  group("a step that waits on a signal", () {
    const sent = TutorialSignal("sent");

    testWidgets("Next stays shut until the signal fires, then finishes", (
      tester,
    ) async {
      final host = await start(tester, [
        _textStep("gate", "Gate", passesOn: sent),
      ]);

      expect(next(tester).onPressed, isNull);
      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.byType(TutorialGuide), findsOneWidget);
      expect(host.outcome, isNull);

      TutorialSignals.fire(sent);
      await tester.pump();
      expect(next(tester).onPressed, isNotNull);

      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.byType(TutorialGuide), findsNothing);
      expect(host.outcome, TutorialOutcome.finished);
    });

    testWidgets("another signal leaves it shut", (tester) async {
      await start(tester, [_textStep("gate", "Gate", passesOn: sent)]);

      TutorialSignals.fire(const TutorialSignal("something-else"));
      await tester.pump();

      expect(next(tester).onPressed, isNull);
    });

    testWidgets("a signal fired on another step is not this one", (
      tester,
    ) async {
      await start(tester, [
        _textStep("plain", "Plain"),
        _textStep("gate", "Gate", passesOn: sent),
      ]);

      TutorialSignals.fire(sent);
      await tester.pump();
      await tester.tap(forward());
      await tester.pumpAndSettle();

      expect(find.text("Gate"), findsOneWidget);
      expect(next(tester).onPressed, isNull);
    });

    testWidgets("a step that moves on turns when the signal fires", (
      tester,
    ) async {
      await start(tester, [
        _textStep("gate", "Gate", passesOn: sent, advance: true),
        _textStep("after", "After"),
      ]);
      expect(find.text("Gate"), findsOneWidget);

      TutorialSignals.fire(sent);
      await tester.pumpAndSettle();
      expect(find.text("After"), findsOneWidget);
      expect(find.text("Gate"), findsNothing);
    });

    testWidgets("walking back to a passed step leaves Next open", (
      tester,
    ) async {
      await start(tester, [
        _textStep("gate", "Gate", passesOn: sent),
        _textStep("after", "After"),
      ]);

      TutorialSignals.fire(sent);
      await tester.pump();
      await tester.tap(forward());
      await tester.pumpAndSettle();
      expect(find.text("After"), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, "Previous"));
      await tester.pumpAndSettle();
      expect(find.text("Gate"), findsOneWidget);
      expect(next(tester).onPressed, isNotNull);
    });
  });

  group("an anchor that moves", () {
    testWidgets("the hole follows it", (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(Brightness.light),
          home: _MovingHost(
            steps: [
              _textStep(
                "one",
                "First",
                anchors: const ["target"],
                mode: TutorialStepMode.interactive,
              ),
              _textStep("two", "Second"),
            ],
          ),
        ),
      );
      await tester.tap(find.text("Start"));
      await tester.pumpAndSettle();
      final host = tester.state<_MovingHostState>(find.byType(_MovingHost));

      await tester.tapAt(Anchors.boxOf("target")!.rect.center);
      await tester.pumpAndSettle();
      expect(host.taps, 1);

      final was = Anchors.boxOf("target")!.rect.center;
      host.move();
      await tester.pumpAndSettle();

      // The hole moved with the anchor: where it was is blocked, where it is
      // takes the tap.
      await tester.tapAt(was);
      await tester.pumpAndSettle();
      expect(host.taps, 1);
      await tester.tapAt(Anchors.boxOf("target")!.rect.center);
      await tester.pumpAndSettle();
      expect(host.taps, 2);
    });
  });
}
