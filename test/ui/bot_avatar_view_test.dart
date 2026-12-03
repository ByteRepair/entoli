import "package:entoli_core/model/bot_avatar/definition.dart";
import "package:entoli_core/model/bot_avatar/frame.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/view/bot_avatar/bot_avatar_view.dart";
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

BotAvatarFrame _frame(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(BotAvatarView, skipOffstage: false),
      matching: find.byType(CustomPaint, skipOffstage: false),
    ),
  );
  return (paint.painter! as BotAvatarPainter).frame.value;
}

/// Pumps [frames] 60 Hz frames, after a few for whatever was under way to
/// settle, and says whether the avatar drew a new frame among them.
Future<bool> _moving(WidgetTester tester, {int frames = 6}) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  final before = _frame(tester);
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  return !identical(_frame(tester), before);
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
      await tester.pump(const Duration(milliseconds: 600));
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
      await tester.pump(const Duration(milliseconds: 16));
      final seen = <BotAvatarFrame>{};
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 1000000 ~/ 60));
        seen.add(_frame(tester));
      }
      expect(seen.length, inInclusiveRange(25, 31));
    });
  });
}
