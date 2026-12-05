import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/transcript/activities/records.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/transcript/transcript.dart";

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
    final row = Transcript.of("c", chat).rows.whereType<MessageRow>().first;
    expect(row.answers["q"]?.word, "Accepted");
    expect(IntegrationAnswer.cancelled.word, "Denied");
    expect(IntegrationAnswer.refused.word, "Denied");
  });

  test("a notification is drawn without its tags", () {
    expect(
      systemNotificationBody(systemNotification(["Job 1 ended."])),
      "Job 1 ended.",
    );
  });

  test("a spent card says what it came to, and opens nothing", () async {
    var opened = 0;
    final card = OutputNode(
      const IntegrationRequestActivity(),
      const Run(chatId: "c"),
      kind: OutputKind.integration,
      label: "Switch on Location",
      opens: (_) async => opened++,
    ).spent("Accepted");
    expect(card.isSpent, isTrue);
    expect(card.outcome, "Accepted");
    await card.open(_NoHandOff());
    expect(opened, 0);
  });
}

class _NoHandOff implements TranscriptHandOff {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
