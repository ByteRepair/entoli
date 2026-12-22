import "dart:math";

import "package:entoli_core/model/bot_avatar/definition.dart";
import "package:entoli_core/model/bot_avatar/frame.dart";
import "package:entoli_core/model/bot_avatar/pose.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/view/bot_avatar/bot_avatar_view.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

final _spec = BotAvatarSpec(
  definition:
      (BotAvatarDefinition.validate({
                "version": 1,
                "id": "box",
                "name": "Box",
                "body": {"path": "M20 20 H80 V80 H20 Z"},
                "eyes": {"x": 50, "y": 46, "spacing": 15, "scale": 1},
              })
              as BotAvatarValid)
          .definition,
  colour: 0x1fbf68,
);

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: child));

const _vsync = Duration(microseconds: 1000000 ~/ 60);

/// Counts paints so a test can see whether an ancestor was dragged into the
/// avatar's repaints.
class _CountingPainter extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
  }

  @override
  bool shouldRepaint(covariant _CountingPainter old) => false;
}

BotAvatarFrame _frameOf(WidgetTester tester, Finder avatar) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: avatar,
      matching: find.byType(CustomPaint, skipOffstage: false),
    ),
  );
  return (paint.painter! as BotAvatarPainter).frame.value;
}

BotAvatarFrame _frame(WidgetTester tester) =>
    _frameOf(tester, find.byType(BotAvatarView, skipOffstage: false));

/// Pumps six 60 Hz frames, after a few for whatever was under way to settle,
/// and says whether the avatar drew a new frame among them.
Future<bool> _moving(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(_vsync);
  }
  final before = _frame(tester);
  for (var i = 0; i < 6; i++) {
    await tester.pump(_vsync);
  }
  return !identical(_frame(tester), before);
}

Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  final frames = duration.inMicroseconds ~/ _vsync.inMicroseconds;
  for (var i = 0; i < frames; i++) {
    await tester.pump(_vsync);
  }
}

void main() {
  group("BotAvatarView", () {
    testWidgets("an avatar that is not painted stops, and starts on paint", (
      tester,
    ) async {
      Widget at({required bool hidden}) => _app(
        Offstage(
          offstage: hidden,
          child: BotAvatarView(spec: _spec, size: 48),
        ),
      );
      await tester.pumpWidget(at(hidden: false));
      expect(await _moving(tester), isTrue);

      await tester.pumpWidget(at(hidden: true));
      expect(
        await _moving(tester),
        isFalse,
        reason: "nothing drawn, nothing run",
      );

      await tester.pumpWidget(at(hidden: false));
      expect(await _moving(tester), isTrue);
    });

    testWidgets("a row built past the viewport sleeps until scrolled to", (
      tester,
    ) async {
      final scroll = ScrollController();
      await tester.pumpWidget(
        _app(
          ListView(
            controller: scroll,
            cacheExtent: 2000,
            children: [
              const SizedBox(height: 1500),
              BotAvatarView(spec: _spec, size: 48),
            ],
          ),
        ),
      );
      expect(
        find.byType(BotAvatarView, skipOffstage: false),
        findsOneWidget,
        reason: "built, in the cache extent",
      );
      expect(await _moving(tester), isFalse);

      scroll.jumpTo(1200);
      expect(await _moving(tester), isTrue);
    });

    testWidgets("one painted but clipped out of sight sleeps until shown", (
      tester,
    ) async {
      final scroll = ScrollController();
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 1500),
                BotAvatarView(spec: _spec, size: 48),
              ],
            ),
          ),
        ),
      );
      expect(await _moving(tester), isFalse);

      scroll.jumpTo(1200);
      expect(await _moving(tester), isTrue);
    });

    testWidgets("it holds its pose while the app is not in front", (
      tester,
    ) async {
      await tester.pumpWidget(_app(BotAvatarView(spec: _spec, size: 48)));
      expect(await _moving(tester), isTrue);

      final held = _frame(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(await _moving(tester), isFalse);
      expect(_frame(tester), same(held), reason: "frozen, not reset");

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await _moving(tester), isTrue);
    });

    testWidgets("idle, it draws at most 30 frames a second", (tester) async {
      await tester.pumpWidget(_app(BotAvatarView(spec: _spec, size: 48)));
      await tester.pump(_vsync);
      final seen = <BotAvatarFrame>{};
      for (var i = 0; i < 60; i++) {
        await tester.pump(_vsync);
        seen.add(_frame(tester));
      }
      expect(seen.length, inInclusiveRange(25, 31));
    });

    testWidgets("paced, its clock keeps the time between frames", (
      tester,
    ) async {
      await tester.pumpWidget(_app(BotAvatarView(spec: _spec, size: 48)));
      await tester.pump(_vsync);
      final paced = <double>[];
      for (var i = 0; i < 90; i++) {
        await tester.pump(_vsync);
        paced.add(_frame(tester).root.f);
      }
      // The idle sway, timed on a clock that runs: it moves through more
      // than a hair over a second and a half.
      final range = paced.reduce(max) - paced.reduce(min);
      expect(range, greaterThan(0.5));
    });

    testWidgets("idle, it settles after a few seconds and wakes on pointer", (
      tester,
    ) async {
      await tester.pumpWidget(_app(BotAvatarView(spec: _spec, size: 48)));
      expect(await _moving(tester), isTrue);
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isFalse, reason: "settled to a still");

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(10, 10));
      await mouse.moveTo(const Offset(20, 20));
      expect(await _moving(tester), isTrue, reason: "pointer wakes it");
      await mouse.removePointer();
    });

    testWidgets("thinking stays live; other moods settle after a hold", (
      tester,
    ) async {
      Widget at(BotMood mood) =>
          _app(BotAvatarView(spec: _spec, size: 48, mood: mood));
      await tester.pumpWidget(at(BotMood.thinking));
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isTrue, reason: "thinking is activity");

      await tester.pumpWidget(at(BotMood.idle));
      expect(await _moving(tester), isTrue, reason: "the hold starts at idle");
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isFalse);

      await tester.pumpWidget(at(BotMood.happy));
      expect(await _moving(tester), isTrue, reason: "the hold starts at happy");
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isFalse, reason: "happy settles too");
    });

    testWidgets("a tap reaction ends into an idle hold, not a still", (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(BotAvatarView(spec: _spec, size: 48, reactToTap: true)),
      );
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isFalse);

      await tester.tap(find.byType(BotAvatarView));
      await tester.pump(_vsync);
      await _pumpFor(tester, const Duration(milliseconds: 5200));
      expect(await _moving(tester), isTrue);
    });

    testWidgets("a rebuild with an equal view and gaze keeps the hold", (
      tester,
    ) async {
      Widget at() => _app(
        BotAvatarView(
          spec: _spec,
          size: 48,
          view: ViewTurn(0.1, 0),
          gaze: Gaze(0.2, 0.3),
        ),
      );
      await tester.pumpWidget(at());
      for (var i = 0; i < 12; i++) {
        await _pumpFor(tester, const Duration(milliseconds: 500));
        await tester.pumpWidget(at());
      }
      expect(await _moving(tester), isFalse);
    });

    testWidgets("focus returning wakes a settled avatar", (tester) async {
      await tester.pumpWidget(_app(BotAvatarView(spec: _spec, size: 48)));
      await _pumpFor(tester, const Duration(seconds: 6));
      expect(await _moving(tester), isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await _moving(tester), isTrue);
    });

    testWidgets("a frame repaints the avatar's boundary, not its parent", (
      tester,
    ) async {
      final parent = _CountingPainter();
      await tester.pumpWidget(
        _app(
          CustomPaint(
            painter: parent,
            child: BotAvatarView(spec: _spec, size: 48),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(BotAvatarView),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      final painted = parent.paints;
      final before = _frame(tester);
      await _pumpFor(tester, const Duration(seconds: 1));
      expect(identical(_frame(tester), before), isFalse, reason: "it moves");
      expect(
        parent.paints,
        painted,
        reason: "only the avatar's layer repaints",
      );
    });

    testWidgets("two idle avatars draw in the same frames", (tester) async {
      Widget avatars(int count) => _app(
        Column(
          children: [
            for (var key = 1; key <= count; key++)
              BotAvatarView(key: ValueKey(key), spec: _spec, size: 48),
          ],
        ),
      );
      await tester.pumpWidget(avatars(1));
      await tester.pump(_vsync);
      // A frame later, out of step with the first until it finds the beat.
      await tester.pumpWidget(avatars(2));
      final changedIn = [<int>{}, <int>{}];
      final last = <BotAvatarFrame?>[null, null];
      for (var i = 0; i < 30; i++) {
        await tester.pump(_vsync);
        for (final (n, key) in [(0, 1), (1, 2)]) {
          final frame = _frameOf(tester, find.byKey(ValueKey(key)));
          if (!identical(frame, last[n])) changedIn[n].add(i);
          last[n] = frame;
        }
      }
      final union = changedIn[0].union(changedIn[1]).where((i) => i > 4);
      expect(union.length, lessThanOrEqualTo(15), reason: "one beat, not two");
    });
  });
}
