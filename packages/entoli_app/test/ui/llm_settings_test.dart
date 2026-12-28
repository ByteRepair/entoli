import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/formatting.dart" show inK;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);

  Future<void> pumpTurns(WidgetTester tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.llms);
    await scrollTo(tester, find.text("Turns"));
  }

  /// The slider under the field captioned [label].
  Finder sliderIn(String label) => find.descendant(
    of: find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first,
    matching: find.byType(Slider),
  );

  /// Whether the slider under the field captioned [label] takes a drag.
  bool sliderLive(WidgetTester tester, String label) =>
      tester.widget<Slider>(sliderIn(label)).onChanged != null;

  Future<void> typeTotalContext(WidgetTester tester, String text) async {
    final shown = find.text("${inK(SettingKeys.defaultTotalContext)} tokens");
    await scrollTo(tester, shown);
    await tester.tap(shown);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      text,
    );
    await tester.tap(find.text("Save"));
    await settleIo(tester);
  }

  testWidgets("retrying is a switch, and off writes no retries", (
    tester,
  ) async {
    await pumpTurns(tester);

    expect(settings().turnRetries, SettingKeys.defaultTurnRetries);
    expect(
      find.textContaining("Carried on automatically up to 5 times"),
      findsOneWidget,
    );

    await tester.tap(find.text("Automatic retry"));
    await settleIo(tester);

    expect(settings().turnRetries, 0);
    expect(find.textContaining("Carried on automatically"), findsNothing);
    // The count stays drawn, dead until retrying is back on.
    expect(sliderLive(tester, "Automatic retry"), isFalse);
  });

  testWidgets("max steps' last stop is Off and writes no limit", (
    tester,
  ) async {
    await pumpTurns(tester);
    await scrollTo(tester, find.text("Max steps per turn"));

    final slider = sliderIn("Max steps per turn");
    expect(
      tester.widget<Slider>(slider).max,
      SettingKeys.turnStepStops.length - 1,
    );
    final left = tester.getTopLeft(slider);
    final right = tester.getTopRight(slider);
    await tester.dragFrom(
      Offset(
        left.dx + (right.dx - left.dx) * 0.95,
        tester.getCenter(slider).dy,
      ),
      Offset.zero,
    );
    await settleIo(tester);

    expect(settings().turnMaxSteps, SettingKeys.turnMaxStepsOff);
    expect(tester.widget<Slider>(slider).label, "Off");
  });

  testWidgets("compact at is dead while auto-compact is off", (tester) async {
    await pumpTurns(tester);
    await scrollTo(tester, find.text("Compact at"));
    expect(sliderLive(tester, "Compact at"), isTrue);

    await tester.tap(find.text("Summarize long conversations"));
    await settleIo(tester);

    expect(settings().autoCompact, isFalse);
    expect(sliderLive(tester, "Compact at"), isFalse);
  });

  testWidgets("total context is typed, and held to its bounds", (tester) async {
    await pumpTurns(tester);

    await typeTotalContext(tester, "1,000");

    expect(settings().totalContext, SettingKeys.minTotalContext);
    expect(find.text("${SettingKeys.minTotalContext} tokens"), findsOneWidget);
  });

  testWidgets("a total context that is not a number is said, not dropped", (
    tester,
  ) async {
    await pumpTurns(tester);

    await typeTotalContext(tester, "lots");

    expect(settings().totalContext, SettingKeys.defaultTotalContext);
    expect(find.text("\"lots\" is not a number."), findsOneWidget);
  });

  testWidgets("compaction has a section of its own", (tester) async {
    await pumpTurns(tester);
    await scrollTo(tester, find.text("Elide old tool results"));

    expect(find.text("Compaction"), findsOneWidget);
    expect(find.text("Total Context"), findsOneWidget);
    expect(find.text("Auto-compact"), findsOneWidget);
    expect(find.text("Recent user messages kept"), findsOneWidget);
    // The response length stays where it was, under Turns.
    expect(find.text("Maximum response length"), findsOneWidget);
    // Auto-compact starts at ninety percent.
    expect(settings().autoCompactPercent, 90);
  });

  testWidgets("the recent user messages budget is typed, and zero is Off", (
    tester,
  ) async {
    await pumpTurns(tester);
    expect(settings().userTailTokens, SettingKeys.defaultUserTailTokens);
    await scrollTo(tester, find.text("${inK(20000)} tokens"));

    await tester.tap(find.text("${inK(20000)} tokens"));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      "0",
    );
    await tester.tap(find.text("Save"));
    await settleIo(tester);

    expect(settings().userTailTokens, 0);
    expect(
      find.text("Off, a summary stands for all of your messages."),
      findsOneWidget,
    );
  });

  testWidgets("old tool results are dropped by a switch and a count", (
    tester,
  ) async {
    await pumpTurns(tester);
    await scrollTo(tester, find.text("Drop old tool results"));

    expect(settings().elideToolResults, isFalse);
    expect(settings().toolResultsKept, isNull);

    await tester.tap(find.text("Drop old tool results"));
    await settleIo(tester);

    expect(settings().elideToolResults, isTrue);
    expect(settings().toolResultsKept, SettingKeys.defaultElideToolResultsKeep);
    expect(
      find.text("${SettingKeys.defaultElideToolResultsKeep}"),
      findsWidgets,
    );

    // Zero is a value: every result is elided.
    await tester.tap(
      find.text("${SettingKeys.defaultElideToolResultsKeep}").last,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      "0",
    );
    await tester.tap(find.text("Save"));
    await settleIo(tester);

    expect(settings().elideToolResultsKeep, 0);
    expect(settings().toolResultsKept, 0);
  });
}
