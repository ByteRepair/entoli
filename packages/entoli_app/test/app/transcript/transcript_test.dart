import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/transcript/activities/records.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/transcript/message.dart"
    show CompactionInsert, MarkInsert;
import "package:entoli_core/transcript/transcript.dart";

import "../../fakes.dart";
import "../../harness.dart";

void main() {
  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime(2026),
    parts: [MessagePart.text(text: text)],
  );

  test("a reaction is no row: it shows on what it answers, and the reply "
      "before it is still the newest row", () {
    final reply = said("r", MessageRole.assistant, "Done.");
    final chat = Chat(
      state: makeState("c"),
      messages: [
        said("u", MessageRole.user, "Go."),
        reply,
        reactionTo(reply, Reaction.fire, id: "x", at: DateTime(2026)),
      ],
    );
    final rows = Transcript.of("c", chat).rows.whereType<MessageRow>().toList();

    expect(rows.map((e) => e.message.id), ["u", "r"]);
    expect(rows.last.last, isTrue);
    expect(rows.last.reactions, ["🔥"]);
  });

  // A turn's own waiting row says it while one runs; with none, nothing would.
  test("a compaction with no turn running ends the rows, and only then", () {
    final chat = Chat(
      state: makeState("c"),
      messages: [said("u", MessageRole.user, "Go.")],
    );
    TranscriptRow tail({required bool compacting, bool running = false}) =>
        Transcript.of(
          "c",
          chat,
          view: ChatViewState(
            chat: chat,
            compacting: compacting,
            isRunning: running,
          ),
        ).rows.last;

    expect(tail(compacting: true), isA<CompactingRow>());
    expect(tail(compacting: true, running: true), isA<MessageRow>());
    expect(tail(compacting: false), isA<MessageRow>());
  });

  test("a request's answer reaches its row, said the way the card says it", () {
    final chat = Chat(
      state: makeState("c"),
      messages: [
        Message(
          id: "r",
          role: MessageRole.assistant,
          createdAt: DateTime(2026),
          parts: const [
            MessagePart.integrationRequest(
              requestId: "q",
              integration: "location",
              label: "Location",
              reason: "For the weather.",
            ),
          ],
        ),
        Message(
          id: "a",
          role: MessageRole.user,
          createdAt: DateTime(2026),
          parts: [
            MessagePart.text(
              text: systemNotification(["The user switched on Location."]),
            ),
            const MessagePart.integrationAnswer(
              requestId: "q",
              answer: IntegrationAnswer.allowed,
            ),
          ],
        ),
      ],
    );
    final rows = Transcript.of("c", chat).rows.whereType<MessageRow>();
    // Only the row compacting the request carries its answer.
    expect(rows.first.answers, {"q": IntegrationAnswer.allowed});
    expect(rows.last.answers, isEmpty);
  });

  test("an answered request's card is spent, saying what it came to", () {
    OutputNode card(IntegrationAnswer? answer, {bool answered = true}) =>
        const IntegrationRequestActivity().node(
              NoSettings(),
              Run(
                chatId: "c",
                part: const MessagePart.integrationRequest(
                  requestId: "q",
                  integration: "location",
                  label: "Location",
                  reason: "For the weather.",
                ),
                answered: answered,
                answer: answer,
              ),
            )
            as OutputNode;
    expect(card(null, answered: false).isSpent, isFalse);
    expect(card(IntegrationAnswer.allowed).outcome, "Accepted");
    expect(card(IntegrationAnswer.cancelled).outcome, "Denied");
    expect(card(IntegrationAnswer.refused).outcome, "Denied");
    expect(card(null).isSpent, isTrue);
    expect(card(null).outcome, isNull);
  });

  test("an answer a later build added reads as answered, outcome unknown", () {
    final part = MessagePart.fromJson({
      "requestId": "q",
      "answer": "askedLater",
      "runtimeType": "integrationAnswer",
    });
    expect(part, isA<IntegrationAnswerPart>());
    expect((part as IntegrationAnswerPart).answer, isNull);
  });

  test("a marker that cut a reply inside it is the reply's own divider", () {
    Chat withCut(int? covered) => Chat(
      state: makeState("c"),
      messages: [
        said("u", MessageRole.user, "Go."),
        Message(
          id: "r",
          role: MessageRole.assistant,
          createdAt: DateTime(2026),
          parts: const [
            MessagePart.text(text: "working"),
            MessagePart.text(text: "done"),
          ],
        ),
      ],
      compactions: [
        ConversationCompaction(
          upToMessageId: "r",
          summary: "The work so far.",
          coveredParts: covered,
        ),
      ],
    );

    // A reply of two parts cut after the first: the divider splits the reply
    // rather than standing under the whole of it.
    final inside = Transcript.of("c", withCut(1)).rows;
    expect(inside.whereType<CompactionRow>(), isEmpty);
    final row = inside.whereType<MessageRow>().last;
    final cut = row.inserts.single as CompactionInsert;
    expect(cut.summary, "The work so far.");
    expect(cut.after, 1);

    // A marker taken between turns covers no part of the reply: it is a row
    // under the whole of it.
    final whole = Transcript.of("c", withCut(null)).rows;
    expect(whole.whereType<MessageRow>().last.inserts, isEmpty);
    expect(whole.last, isA<CompactionRow>());

    // A cut the reply has not written past yet is held at its end, so the
    // divider keeps its place as the rest of the reply streams in.
    for (final covered in [2, 3]) {
      final rows = Transcript.of("c", withCut(covered)).rows;
      expect(rows.whereType<CompactionRow>(), isEmpty);
      final insert = rows.whereType<MessageRow>().last.inserts.single;
      expect((insert as CompactionInsert).after, 2);
    }
  });

  test("a change to the chat's work that landed inside a reply is its own", () {
    const mark = PlanMark(
      afterMessageId: "r",
      change: PlanChange.activated,
      title: "Ship it",
      afterParts: 1,
    );
    Chat withMark(int parts, {PlanMark? placed}) => Chat(
      state: makeState("c"),
      messages: [
        Message(
          id: "r",
          role: MessageRole.assistant,
          createdAt: DateTime(2026),
          parts: [
            const MessagePart.toolCall(
              toolCall: ToolCall(id: "c1", name: "present_plan"),
            ),
            for (var i = 1; i < parts; i++) MessagePart.text(text: "said $i"),
          ],
        ),
      ],
      planMarks: [placed ?? mark],
    );

    // Mid-reply: the label is drawn after the call that accepted it, whether
    // or not the reply has written past it yet.
    for (final count in [1, 2, 3]) {
      final rows = Transcript.of("c", withMark(count)).rows;
      expect(rows.whereType<PlanRow>(), isEmpty);
      final insert =
          rows.whereType<MessageRow>().single.inserts.single as MarkInsert;
      expect(insert.after, 1);
      expect((insert.row as PlanRow).mark, mark);
    }

    // A mark that landed before the reply's first part stands at its top.
    final top = Transcript.of(
      "c",
      withMark(
        2,
        placed: const PlanMark(
          afterMessageId: "r",
          change: PlanChange.activated,
          title: "Ship it",
          afterParts: 0,
        ),
      ),
    ).rows;
    expect(top.whereType<PlanRow>(), isEmpty);
    expect(
      (top.whereType<MessageRow>().single.inserts.single as MarkInsert).after,
      0,
    );

    // A mark with no place of its own stands after the whole message.
    final whole = Transcript.of(
      "c",
      withMark(
        2,
        placed: const PlanMark(
          afterMessageId: "r",
          change: PlanChange.activated,
          title: "Ship it",
        ),
      ),
    ).rows;
    expect(whole.whereType<MessageRow>().single.inserts, isEmpty);
    expect(whole.last, isA<PlanRow>());
  });

  test("a notification is drawn without its tags", () {
    expect(
      systemNotificationBody(systemNotification(["Job 1 ended."])),
      "Job 1 ended.",
    );
  });
}
