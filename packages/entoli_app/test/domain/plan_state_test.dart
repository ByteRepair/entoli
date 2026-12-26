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
      expect(
        PlanCommand.parse(wired.arguments).runtimeType,
        command.runtimeType,
      );
    }
  });

  test("resuming a plan is the callback a model answers", () {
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
    ChatRecord mark(String after, PlanChange change, {String? reason}) =>
        ChatRecord.plan(
          afterMessageId: after,
          change: change,
          title: "Ship it",
          reason: reason,
        );

    test("replay folds the records into the plan a restart reloads", () {
      final records = [
        ...recordsOf([
          said("ask", MessageRole.user),
          said("reply", MessageRole.assistant),
        ]),
        mark("ask", PlanChange.activated),
        mark("reply", PlanChange.paused, reason: "Later."),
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
      // A cleared plan stays cleared: a stale mark for the same title moves
      // nothing.
      final moves = <(List<PlanMark>, PlanState)>[
        (
          [_mark(PlanChange.cleared)],
          const PlanState(title: "Ship it", status: PlanStatus.cleared),
        ),
        (
          [
            _mark(PlanChange.cleared),
            _mark(PlanChange.paused, reason: "Later."),
          ],
          const PlanState(title: "Ship it", status: PlanStatus.cleared),
        ),
        ([_mark(PlanChange.resumed)], const PlanState(title: "Ship it")),
        (
          [
            _mark(PlanChange.resumed),
            _mark(PlanChange.done, reason: "All tasks done."),
          ],
          const PlanState(
            title: "Ship it",
            status: PlanStatus.done,
            reason: "All tasks done.",
          ),
        ),
        (
          [_mark(PlanChange.answered, reason: "Plan paused: Ship it")],
          const PlanState(
            title: "Ship it",
            status: PlanStatus.paused,
            reason: "Later.",
          ),
        ),
      ];
      for (final (extra, expected) in moves) {
        expect(PlanState.of([...chat.planMarks, ...extra]), expected);
      }
    });

    test("a rewind past where it was activated takes the plan with it", () {
      final records = [
        ...recordsOf([said("first", MessageRole.user)]),
        ...recordsOf([said("ask", MessageRole.user)]),
        mark("ask", PlanChange.activated),
        const ChatRecord.rewind(messageId: "ask"),
      ];
      final chat = chatFrom(makeState("c"), records);

      expect(chat.planMarks, isEmpty);
      expect(chat.planState, isNull);
    });

    test("a mark about another plan moves nothing", () {
      expect(
        PlanState.of([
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
  });
}

PlanMark _mark(PlanChange change, {String? reason}) => PlanMark(
  afterMessageId: "m",
  change: change,
  title: "Ship it",
  reason: reason,
);
