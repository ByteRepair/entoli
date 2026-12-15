import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/todo.dart";

String _args(List<(String, String)> items) => jsonEncode({
  "todos": [
    for (final (content, status) in items)
      {"content": content, "status": status},
  ],
});

Message _reply(
  String id,
  List<(String, String)> items, {
  int returnCode = 0,
  String? author,
}) => Message(
  id: id,
  role: MessageRole.assistant,
  createdAt: DateTime(2026),
  author: author,
  parts: [
    MessagePart.toolCall(
      toolCall: ToolCall(
        id: "c-$id",
        name: todoToolName,
        argumentsJson: _args(items),
      ),
    ),
    MessagePart.toolResult(
      result: ToolResult(callId: "c-$id", returnCode: returnCode, output: ""),
    ),
  ],
);

Message _prompt(String id) => Message(
  id: id,
  role: MessageRole.user,
  createdAt: DateTime(2026),
  parts: const [MessagePart.text(text: "next")],
);

void main() {
  test("a list with an unknown status or an empty task is not one", () {
    expect(TodoList.parse(_args([("one", "started")])), isNull);
    expect(TodoList.parse(_args([("  ", "pending")])), isNull);
    expect(TodoList.parse('{"todos": "one"}'), isNull);
    expect(TodoList.parse(_args([])), isNotNull);
  });

  test("the newest call that ran is the list; a refused one wrote none", () {
    final list = TodoList.latestIn([
      _reply("a", [("first", "pending")]),
      _reply("b", [("refused", "pending")], returnCode: 1),
    ]);

    expect(list!.items.single.content, "first");
  });

  test("a new prompt does not put the last list away", () {
    final earlier = _reply("a", [("one", "pending")]);

    expect(
      TodoList.latestIn([_prompt("p"), earlier])!.items.single.content,
      "one",
    );
    expect(
      TodoList.latestIn([earlier, _prompt("p")])!.items.single.content,
      "one",
    );
  });

  test("the newest call replaces the list and an empty one clears it", () {
    final messages = [
      _prompt("p0"),
      _reply("a", [("one", "completed"), ("two", "in_progress")]),
      _prompt("p1"),
      _reply("b", [("three", "pending")]),
    ];

    expect(TodoList.latestIn(messages)!.items.single.content, "three");

    // An empty list, not the one behind it.
    final cleared = TodoList.latestIn([...messages, _reply("c", [])]);
    expect(cleared!.isEmpty, isTrue);
  });

  test("a peer's list is not another participant's to finish", () {
    final theirs = _reply("a", [("one", "pending")], author: "@scout");
    final mine = _reply("b", [("two", "in_progress")], author: "@athena");
    final log = [_prompt("p"), theirs, mine];

    expect(TodoList.latestIn(log)!.items.single.content, "two");
    expect(
      TodoList.latestIn(log, viewer: "athena")!.items.single.content,
      "two",
    );
    expect(TodoList.latestIn([_prompt("p"), theirs], viewer: "athena"), isNull);
  });
}
