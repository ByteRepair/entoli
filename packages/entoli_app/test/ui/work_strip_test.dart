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

  testWidgets("the strip draws each layer's state, one set of controls", (
    tester,
  ) async {
    final rows =
        <
          ({
            String name,
            ChatGoal? goal,
            PlanState? plan,
            (int, int)? progress,
            String shows,
            String pauseTip,
            String pauseCommand,
            String clearTip,
            String clearCommand,
          })
        >[
          (
            name: "a goal alone",
            goal: const ChatGoal(objective: "ship it"),
            plan: null,
            progress: null,
            shows: "ship it",
            pauseTip: "Pause the goal",
            pauseCommand: "/goal pause",
            clearTip: "Clear the goal",
            clearCommand: "/goal clear",
          ),
          (
            name: "a plan",
            goal: null,
            plan: const PlanState(title: "Ship it"),
            progress: (1, 2),
            shows: "1 of 2 tasks done",
            pauseTip: "Pause the plan",
            pauseCommand: "/plan pause",
            clearTip: "Clear the plan",
            clearCommand: "/plan clear",
          ),
          (
            name: "a plan and its goal, the plan steering",
            goal: const ChatGoal(objective: "ship it"),
            plan: const PlanState(title: "Ship it"),
            progress: (0, 1),
            shows: "0 of 1 tasks done",
            pauseTip: "Pause the plan",
            pauseCommand: "/plan pause",
            clearTip: "Clear the plan",
            clearCommand: "/plan clear",
          ),
          (
            name: "a paused plan resumes and still steers",
            goal: const ChatGoal(objective: "ship it"),
            plan: const PlanState(
              title: "Ship it",
              status: PlanStatus.paused,
              reason: "Paused by you.",
            ),
            progress: (1, 2),
            shows: "Plan paused",
            pauseTip: "Resume the plan",
            pauseCommand: "/plan resume",
            clearTip: "Clear the plan",
            clearCommand: "/plan clear",
          ),
          (
            name: "a finished plan leaves the goal its controls",
            goal: const ChatGoal(objective: "ship it"),
            plan: const PlanState(title: "Ship it", status: PlanStatus.done),
            progress: (1, 1),
            shows: "Plan done",
            pauseTip: "Pause the goal",
            pauseCommand: "/goal pause",
            clearTip: "Clear the goal",
            clearCommand: "/goal clear",
          ),
        ];
    for (final row in rows) {
      final sent = await pumpStrip(
        tester,
        goal: row.goal,
        plan: row.plan,
        progress: row.progress,
      );
      expect(
        find.textContaining(row.shows, findRichText: true),
        findsOneWidget,
        reason: row.name,
      );
      await tester.tap(find.byTooltip(row.pauseTip));
      await tester.tap(find.byTooltip(row.clearTip));
      expect(sent, [row.pauseCommand, row.clearCommand], reason: row.name);
    }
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
