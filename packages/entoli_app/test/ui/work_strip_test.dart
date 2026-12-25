import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_app/ui/chat/widgets/work_strip.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<List<String>> pumpStrip(
    WidgetTester tester, {
    ChatGoal? goal,
    PlanState? plan,
    (int, int)? progress,
  }) async {
    final sent = <String>[];
    await app.pump(
      tester,
      Scaffold(
        body: WorkStrip(
          goal: goal,
          plan: plan,
          progress: progress,
          onCommand: sent.add,
        ),
      ),
    );
    return sent;
  }

  testWidgets("a goal alone reads as it did, its controls sending /goal", (
    tester,
  ) async {
    final sent = await pumpStrip(
      tester,
      goal: const ChatGoal(objective: "ship it"),
    );
    expect(find.textContaining("ship it", findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip("Pause the goal"));
    await tester.tap(find.byTooltip("Clear the goal"));
    expect(sent, ["/goal pause", "/goal clear"]);
  });

  testWidgets("a plan shows its progress and its controls send /plan", (
    tester,
  ) async {
    final sent = await pumpStrip(
      tester,
      plan: const PlanState(title: "Ship it"),
      progress: (1, 2),
    );
    expect(
      find.textContaining("Plan active", findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining("Ship it", findRichText: true), findsOneWidget);
    expect(
      find.textContaining("1 of 2 tasks done", findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip("Pause the plan"));
    await tester.tap(find.byTooltip("Clear the plan"));
    expect(sent, ["/plan pause", "/plan clear"]);
  });

  testWidgets("a plan and its goal are one strip, the plan steering", (
    tester,
  ) async {
    final sent = await pumpStrip(
      tester,
      goal: const ChatGoal(objective: "ship it"),
      plan: const PlanState(title: "Ship it"),
      progress: (0, 1),
    );
    expect(find.textContaining("ship it", findRichText: true), findsOneWidget);
    expect(
      find.textContaining("0 of 1 tasks done", findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip("Pause the plan"));
    await tester.tap(find.byTooltip("Clear the plan"));
    expect(sent, ["/plan pause", "/plan clear"]);
  });

  testWidgets("a paused plan resumes and still steers the work", (
    tester,
  ) async {
    final sent = await pumpStrip(
      tester,
      goal: const ChatGoal(objective: "ship it"),
      plan: const PlanState(
        title: "Ship it",
        status: PlanStatus.paused,
        reason: "Paused by you.",
      ),
      progress: (1, 2),
    );
    expect(
      find.textContaining("Plan paused", findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip("Resume the plan"));
    await tester.tap(find.byTooltip("Clear the plan"));
    expect(sent, ["/plan resume", "/plan clear"]);
  });

  testWidgets("a finished plan leaves the goal its controls", (tester) async {
    final sent = await pumpStrip(
      tester,
      goal: const ChatGoal(objective: "ship it"),
      plan: const PlanState(title: "Ship it", status: PlanStatus.done),
      progress: (1, 1),
    );
    expect(
      find.textContaining("Plan done", findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip("Pause the goal"));
    await tester.tap(find.byTooltip("Clear the goal"));
    expect(sent, ["/goal pause", "/goal clear"]);
  });

  testWidgets("a cleared plan draws nothing, its goal alone remaining", (
    tester,
  ) async {
    await pumpStrip(
      tester,
      plan: const PlanState(title: "Ship it", status: PlanStatus.cleared),
    );
    expect(
      find.textContaining("Plan cleared", findRichText: true),
      findsNothing,
    );

    final sent = await pumpStrip(
      tester,
      goal: const ChatGoal(objective: "ship it"),
      plan: const PlanState(title: "Ship it", status: PlanStatus.cleared),
    );
    expect(find.textContaining("ship it", findRichText: true), findsOneWidget);
    expect(sent, isEmpty);
  });
}
