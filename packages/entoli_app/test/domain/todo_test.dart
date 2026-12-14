import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/todo.dart";

String _args(List<(String, String)> items) => jsonEncode({
  "todos": [
    for (final (content, status) in items)
      {"content": content, "status": status},
  ],
});

Message _reply(String id, List<(String, String)> items, {int returnCode = 0}) =>
    Message(
      id: id,
      role: MessageRole.assistant,
      createdAt: DateTime(2026),
      parts: [
        MessagePart.toolCall(
          toolCall: ToolCall(
            id: "c-$id",
            name: todoToolName,
            argumentsJson: _args(items),
          ),
        ),
        MessagePart.toolResult(
          result: ToolResult(
            callId: "c-$id",
            returnCode: returnCode,
            output: "",
          ),
        ),
      ],
    );

Message _prompt(String id) => Message(
  id: id,
  role: MessageRole.user,
  createdAt: DateTime(2026),
  parts: const [MessagePart.text(text: "next")],
);

Message _plain(String id) => Message(
  id: id,
  role: MessageRole.assistant,
  createdAt: DateTime(2026),
  parts: const [MessagePart.text(text: "nothing to track")],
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

  test("a new prompt puts the last turn's list away", () {
    final earlier = _reply("a", [("one", "pending")]);

    expect(TodoList.ofLastTurn([_prompt("p"), earlier]), isNotNull);
    expect(TodoList.ofLastTurn([earlier, _prompt("p")]), isNull);
  });

  test("a say queued behind a turn leaves the list up until its turn", () {
    final earlier = _reply("a", [("one", "pending")]);
    // Said while the turn ran, so it landed behind the reply it is queued
    // behind — the log is the queue — and reads as a prompt nothing answered.
    final queued = [_prompt("p0"), earlier, _prompt("p1")];

    // The turn it was said over is still being worked through: the list is
    // the work in hand, not one the user moved past, so it stays.
    expect(TodoList.ofLastTurn(queued, running: true), isNotNull);
    // Nothing running, so it is the next prompt and the list goes.
    expect(TodoList.ofLastTurn(queued), isNull);

    // Its own turn opening is a reply landing behind it: the walk reaches it
    // as a prompt then, and the list it belongs to is put away.
    final opened = [...queued, _plain("b")];
    expect(TodoList.ofLastTurn(opened, running: true), isNull);
  });

  test("the surface reads the list through what the room is doing", () {
    final queued = [
      _prompt("p0"),
      _reply("a", [("one", "pending")]),
      _prompt("p1"),
    ];
    ChatViewState during({required bool running}) => ChatViewState(
      chat: Chat(
        state: ChatState(
          id: "c",
          title: "chat",
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
        messages: queued,
      ),
      isRunning: running,
    );

    expect(during(running: true).todos, isNotNull);
    expect(during(running: false).todos, isNull);
  });
}
