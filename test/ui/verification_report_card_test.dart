import "dart:convert";
import "dart:io";

import "package:entoli_core/model/cards/card_script.dart";
import "package:entoli_core/model/cards/layout.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activities/weather.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/view/chat/cards/card_node_view.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

/// Byte Repair's report card, read from the skill as it ships: the layout
/// draws the data report.py writes, and the script moves between its views.
/// The activity under it is any; only the card is under test.
void main() {
  final dir = p.join(
    "assets",
    "prompts",
    "projects",
    "byte-repair",
    "skills",
    "verification-report",
  );
  String read(String path) => File(p.join(dir, path)).readAsStringSync();

  final layout = CardLayout.parse(read("ui/report.xml"));
  final script = CardScript.parse(read("ui/report.lua"));
  Map<String, dynamic> preview() =>
      jsonDecode(Frontmatter.parse(read("SKILL.md")).cards["report"]!)
          as Map<String, dynamic>;

  test("the preview data has every field the card reads", () {
    expect(layout.missingFrom(preview()), isEmpty);
  });

  test("a view button shows that view alone", () {
    final coverage = script.update(preview(), on: "view", value: "coverage");
    expect(coverage["show_coverage"], isTrue);
    expect(coverage.containsKey("show_results"), isFalse);

    final results = script.update(coverage, on: "view", value: "results");
    expect(results["show_results"], isTrue);
    expect(results.containsKey("show_coverage"), isFalse);
  });

  test("a function's name opens and closes its counterexample, and only "
      "its own", () {
    bool? open(Map<String, dynamic> data, String name) =>
        (data["functions"] as List).firstWhere((f) => f["name"] == name)["open"]
            as bool?;

    final closed = script.update(preview(), on: "open", value: "parse_int");
    expect(open(closed, "parse_int"), isNull);

    final opened = script.update(closed, on: "open", value: "skip_ws");
    expect(open(opened, "skip_ws"), isTrue);
    expect(open(opened, "parse_int"), isNull);
    // The rest of the data comes back as it went in.
    expect(opened["coverage"], preview()["coverage"]);
  });

  /// The card drawn from [data]; what it answers draws it again from what
  /// the last press wrote.
  Future<Future<void> Function()> draw(
    WidgetTester tester,
    Map<String, dynamic> data,
  ) async {
    Map<String, dynamic>? state;
    Future<void> pump() {
      const activity = WeatherActivity();
      const run = Run(chatId: "c", callId: "r1");
      final node = CardNode(
        activity,
        run,
        label: LabelNode(
          activity,
          run,
          glyph: TranscriptGlyph.weather,
          text: "show_card",
        ),
        card: ToolCard(
          kind: "skill.verification-report.report",
          data: data,
          layout: read("ui/report.xml"),
          script: read("ui/report.lua"),
        ),
        state: state,
        write: (next) async => state = next,
      );
      return tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CardNodeView(node, label: const Text("show_card")),
              ),
            ),
          ),
        ),
      );
    }

    await pump();
    return pump;
  }

  testWidgets("draws the results, then the coverage on a press", (
    tester,
  ) async {
    final redraw = await draw(tester, preview());

    expect(find.text("ini-parser"), findsOneWidget);
    expect(find.textContaining("array bounds violated"), findsOneWidget);
    expect(find.text("len = 1"), findsOneWidget);
    expect(find.text("Branch"), findsNothing);

    await tester.tap(find.text("Coverage"));
    await redraw();

    expect(find.text("Branch"), findsOneWidget);
    expect(find.text("82.5%"), findsOneWidget);
    expect(find.text("len = 1"), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
