import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";

Message _message(String id, MessageRole role, String text) => Message(
  id: id,
  role: role,
  createdAt: DateTime(2026),
  parts: [MessagePart.text(text: text)],
);

void main() {
  group("Asked.fromLog", () {
    final log = [
      _message("u1", MessageRole.user, "set up the dependencies"),
      _message("a1", MessageRole.assistant, "I'll run npm install next."),
      _message("u2", MessageRole.user, "  "),
    ];

    test("a new turn's message answers the last reply in the log", () {
      final said = _message("u3", MessageRole.user, "do this");
      final asked = Asked.fromLog(log, said);
      expect(asked.said, "do this");
      expect(asked.earlier, ["set up the dependencies"]);
      expect(asked.answering, "I'll run npm install next.");
      expect(asked.steered, isEmpty);
    });

    test("a resumed turn's message is read where it sits in the log", () {
      final said = _message("u3", MessageRole.user, "do this");
      final asked = Asked.fromLog([
        ...log,
        said,
        _message("a2", MessageRole.assistant, "Running it now"),
      ], said);
      expect(asked.earlier, ["set up the dependencies"]);
      expect(
        asked.answering,
        "I'll run npm install next.",
        reason: "the interrupted turn's own reply is not what was answered",
      );
    });

    test("a steer is added after what was steered before", () {
      final asked = Asked(said: "go", steered: ["one"]).steer(" two ");
      expect(asked.steered, ["one", "two"]);
      expect(asked.said, "go");
    });

    test("what was steered into an earlier turn is among what was said", () {
      final asked = Asked.fromLog([
        ...log,
        Message(
          id: "a2",
          role: MessageRole.assistant,
          createdAt: DateTime(2026),
          parts: [
            MessagePart.steer(
              message: _message("s1", MessageRole.user, "make it a PR"),
            ),
          ],
        ),
      ], _message("u3", MessageRole.user, "go on"));
      expect(asked.earlier, ["set up the dependencies", "make it a PR"]);
    });

    test("the calls the user answered are kept, and only those", () {
      Message called(String id, PermissionSource by, PermissionDecision said) =>
          Message(
            id: id,
            role: MessageRole.assistant,
            createdAt: DateTime(2026),
            parts: [
              MessagePart.toolCall(
                toolCall: ToolCall(
                  id: id,
                  name: "bash",
                  argumentsJson: id,
                  argumentsText: id,
                ),
              ),
              MessagePart.toolResult(
                result: ToolResult(
                  callId: id,
                  returnCode: 0,
                  output: "",
                  decidedBy: by,
                  decided: said,
                ),
              ),
            ],
          );
      final asked = Asked.fromLog([
        called("push", PermissionSource.human, PermissionDecision.allow),
        called("ls", PermissionSource.classifier, PermissionDecision.allow),
        called("merge", PermissionSource.human, PermissionDecision.deny),
      ], _message("u3", MessageRole.user, "go on"));
      expect(
        [for (final a in asked.answered) (a.argumentsJson, a.allowed)],
        [("push", true), ("merge", false)],
      );
    });
  });

  test("a request with nothing to say is none", () {
    expect(
      ClassifierRequest.of(
        asked: Asked(said: " "),
        goal: "",
      ),
      isNull,
    );
    expect(ClassifierRequest.of(goal: "ship it"), isNotNull);
  });
}
