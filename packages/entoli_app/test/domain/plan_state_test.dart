import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/model/wired_skill.dart";

import "../harness.dart" show makeState;

void main() {
  test("a plan command's text reads back as that command", () {
    for (final command in const <PlanCommand>[
      PlanShow(),
      PlanPause(),
      PlanResume(),
      PlanClear(),
    ]) {
      final wired = wiredSkillFromText(command.text)!;
      expect(wired.skill, WiredSkill.plan);
      expect(planCommandOf(wired.arguments).runtimeType, command.runtimeType);
    }
  });

  test("resuming a plan is the callback a model answers", () {
    expect(wiredSkillFromText("/plan")?.skill, WiredSkill.plan);
    expect(wiredRunsModel("/plan resume"), isTrue);
    expect(wiredRunsModel("/plan pause"), isFalse);
    expect(wiredRunsModel("/plan clear"), isFalse);
    expect(wiredRunsModel("/plan"), isFalse);
  });

  group("the plan state is the log's", () {
    final at = DateTime.utc(2026, 11, 6);
    Message said(String id, MessageRole role) => Message(
      id: id,
      role: role,
      createdAt: at,
      parts: [MessagePart.text(text: id)],
    );
    ChatRecord mark(
      String after,
      PlanChange change, {
      String? title,
      String? reason,
    }) => ChatRecord.plan(
      afterMessageId: after,
      change: change,
      title: title,
      reason: reason,
    );

    test("replay folds the records into the plan a restart reloads", () {
      final records = [
        ...recordsOf([
          said("ask", MessageRole.user),
          said("reply", MessageRole.assistant),
        ]),
        mark("ask", PlanChange.activated, title: "Ship it"),
        mark("reply", PlanChange.paused, title: "Ship it", reason: "Later."),
      ];
      final chat = chatFrom(makeState("c"), records);

      expect(chat.planMarks.map((m) => m.change), [
        PlanChange.activated,
        PlanChange.paused,
      ]);
      expect(
        chat.planState,
        const PlanState(
          title: "Ship it",
          status: PlanStatus.paused,
          reason: "Later.",
        ),
      );
      expect(
        planStateOf([...chat.planMarks, _mark(PlanChange.cleared)]),
        const PlanState(title: "Ship it", status: PlanStatus.cleared),
      );
      // A cleared plan stays cleared: a stale mark for the same title moves
      // nothing.
      expect(
        planStateOf([
          ...chat.planMarks,
          _mark(PlanChange.cleared),
          _mark(PlanChange.paused, reason: "Later."),
        ]),
        const PlanState(title: "Ship it", status: PlanStatus.cleared),
      );
      expect(
        planStateOf([...chat.planMarks, _mark(PlanChange.resumed)]),
        const PlanState(title: "Ship it"),
      );
      expect(
        planStateOf([
          ...chat.planMarks,
          _mark(PlanChange.resumed),
          _mark(PlanChange.done, reason: "All tasks done."),
        ]),
        const PlanState(
          title: "Ship it",
          status: PlanStatus.done,
          reason: "All tasks done.",
        ),
      );
    });

    test("the record reads back off the log", () {
      final records = [
        ...recordsOf([said("ask", MessageRole.user)]),
        mark("ask", PlanChange.activated, title: "Ship it"),
      ];
      final round = decodeLog(encodeLog(records));
      final chat = chatFrom(makeState("c"), round);
      expect(chat.planState, const PlanState(title: "Ship it"));
    });

    test("a rewind past where it was activated takes the plan with it", () {
      final records = [
        ...recordsOf([said("first", MessageRole.user)]),
        ...recordsOf([said("ask", MessageRole.user)]),
        mark("ask", PlanChange.activated, title: "Ship it"),
        const ChatRecord.rewind(messageId: "ask"),
      ];
      final chat = chatFrom(makeState("c"), records);

      expect(chat.planMarks, isEmpty);
      expect(chat.planState, isNull);
    });

    test("a mark about another plan moves nothing", () {
      expect(
        planStateOf([
          _mark(PlanChange.activated),
          const PlanMark(
            afterMessageId: "m",
            change: PlanChange.paused,
            title: "an older plan",
          ),
        ]),
        const PlanState(title: "Ship it"),
      );
    });

    test("an answered mark leaves the plan as it was", () {
      final marks = [
        _mark(PlanChange.activated),
        _mark(PlanChange.paused, reason: "Paused by you."),
        _mark(PlanChange.answered, reason: "Plan paused: Ship it"),
      ];
      expect(
        planStateOf(marks),
        const PlanState(
          title: "Ship it",
          status: PlanStatus.paused,
          reason: "Paused by you.",
        ),
      );
    });
  });
}

PlanMark _mark(PlanChange change, {String? reason}) => PlanMark(
  afterMessageId: "m",
  change: change,
  title: "Ship it",
  reason: reason,
);
