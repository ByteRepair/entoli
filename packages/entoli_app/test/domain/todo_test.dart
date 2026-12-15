import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/system_notification.dart";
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

Message _plain(String id) => Message(
  id: id,
  role: MessageRole.assistant,
  createdAt: DateTime(2026),
  parts: const [MessagePart.text(text: "nothing to track")],
);

Message _reminder(String id, {String to = "@athena"}) => Message(
  id: id,
  role: MessageRole.user,
  createdAt: DateTime(2026),
  addressees: [to],
  parts: [
    MessagePart.text(
      text: systemNotification([
        "$todoReminderLead 1 task(s) not completed:",
        "[ ] one",
      ]),
    ),
  ],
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

  test("a say queued behind a turn leaves the list where it is", () {
    final earlier = _reply("a", [("one", "pending")]);
    // Said while the turn ran, so it landed behind the reply it is queued
    // behind — the log is the queue — and reads as a prompt nothing answered.
    // The list is the chat's, so neither the say nor its own turn touching the
    // log changes which list the chat has.
    final queued = [_prompt("p0"), earlier, _prompt("p1")];

    expect(TodoList.latestIn(queued), isNotNull);
    expect(TodoList.latestIn([...queued, _plain("b")]), isNotNull);
  });

  test("the newest call replaces the list and an empty one clears it", () {
    final messages = [
      _prompt("p0"),
      _reply("a", [("one", "completed"), ("two", "in_progress")]),
      _prompt("p1"),
      _reply("b", [("three", "pending")]),
    ];

    expect(TodoList.latestIn(messages)!.items.single.content, "three");

    // A cleared list is an empty one, not the list behind it: nothing is left
    // to work from, and the strip draws nothing.
    final cleared = TodoList.latestIn([...messages, _reply("c", [])]);
    expect(cleared, isNotNull);
    expect(cleared!.isEmpty, isTrue);
  });

  test("a peer's list is not another participant's to finish", () {
    final theirs = _reply("a", [("one", "pending")], author: "@scout");
    final mine = _reply("b", [("two", "in_progress")], author: "@athena");
    final log = [_prompt("p"), theirs, mine];

    // What the chat shows is the newest, whoever wrote it.
    expect(TodoList.latestIn(log)!.items.single.content, "two");
    // What a participant carries on is its own, or one with no author at all.
    expect(
      TodoList.latestIn(log, viewer: "athena")!.items.single.content,
      "two",
    );
    expect(TodoList.latestIn([_prompt("p"), theirs], viewer: "athena"), isNull);
  });

  test("the reminder is due only after a gap since the list or the last "
      "reminder", () {
    final list = _reply("a", [("one", "pending")]);
    final opened = [_prompt("p0"), list];
    expect(todoReminderDue(opened, "athena"), isFalse);

    // Four messages later is still short of the gap.
    final short = [
      ...opened,
      _prompt("p1"),
      _plain("b"),
      _prompt("p2"),
      _plain("c"),
    ];
    expect(todoReminderDue(short, "athena"), isFalse);

    final due = [...short, _prompt("p3"), _plain("d")];
    expect(todoReminderDue(due, "athena"), isTrue);

    // The reminder it lands is the newest mark: the gap starts again.
    final reminded = [...due, _reminder("n"), _prompt("p4"), _plain("e")];
    expect(todoReminderDue(reminded, "athena"), isFalse);
  });

  test("a finished or cleared list is not reminded of", () {
    final done = _reply("a", [("one", "completed")]);
    final cleared = _reply("b", []);

    expect(todoReminderDue([_prompt("p0"), done], "athena"), isFalse);
    expect(todoReminderDue([_prompt("p0"), cleared], "athena"), isFalse);
  });

  test("a peer's list and a peer's reminder do not reset my gap", () {
    final mine = _reply("a", [("one", "pending")], author: "@athena");
    final log = [
      _prompt("p0"),
      mine,
      _prompt("p1"),
      _plain("b"),
      _prompt("p2"),
      _plain("c"),
      _reply("t", [("x", "pending")], author: "@scout"),
      _reminder("n", to: "@scout"),
    ];

    // My own list is six messages back, whatever the peer wrote since.
    expect(todoReminderDue(log, "athena"), isTrue);
    // The peer's list was written a message ago, so theirs is not due.
    expect(todoReminderDue(log, "scout"), isFalse);
  });

  test("the reminder says what the list holds, marks and all", () {
    final list = TodoList([
      const TodoItem("first", TodoStatus.completed),
      const TodoItem("second", TodoStatus.inProgress),
    ]);
    final text = todoReminderNotification(list);
    final body = systemNotificationBody(text);

    expect(isSystemNotification(text), isTrue);
    expect(body, contains("$todoReminderLead 1 task(s) not completed:"));
    expect(body, contains("[x] first"));
    expect(body, contains("[ ] second"));
    expect(isTodoReminder(_reminder("n")), isTrue);
    expect(isTodoReminder(_prompt("p")), isFalse);
  });
}
