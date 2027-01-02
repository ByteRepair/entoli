import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/model/todo.dart";
import "package:entoli_core/model/todo_reminder.dart";

Message _message(
  MessageRole role, {
  String? author,
  List<MessagePart> parts = const [MessagePart.text(text: "said")],
}) => Message(
  id: "m",
  role: role,
  createdAt: DateTime(2026),
  author: author,
  parts: parts,
);

/// A reply whose `todo` call wrote one task of each of [statuses].
Message _list(List<TodoStatus> statuses, {String author = "@athena"}) =>
    _message(
      MessageRole.assistant,
      author: author,
      parts: [
        MessagePart.toolCall(
          toolCall: ToolCall(
            id: "c",
            name: todoToolName,
            argumentsJson: jsonEncode({
              "todos": [
                for (final status in statuses)
                  {"content": "task", "status": status.wire},
              ],
            }),
          ),
        ),
      ],
    );

List<Message> _exchanges(int count) => [
  for (var i = 0; i < count; i++) ...[
    _message(MessageRole.user),
    _message(MessageRole.assistant),
  ],
];

const _open = TodoList([
  TodoItem("first", TodoStatus.completed),
  TodoItem("second", TodoStatus.inProgress),
]);

Message _reminder(String to) =>
    const TodoReminder(_open).message(id: "n", to: to);

void main() {
  TodoReminder? due(List<Message> log, [String viewer = "athena"]) =>
      TodoReminder.due(log, viewer: viewer);

  test("is due a gap after the list was written", () {
    final list = _list([TodoStatus.pending]);
    expect(due([list, ..._exchanges(2)]), isNull);
    expect(due([list, ..._exchanges(3)]), isNotNull);
  });

  test("is due a gap after the last one", () {
    final reminded = [
      _list([TodoStatus.pending]),
      ..._exchanges(3),
      _reminder("athena"),
    ];
    expect(due([...reminded, ..._exchanges(2)]), isNull);
    expect(due([...reminded, ..._exchanges(3)]), isNotNull);
  });

  test("is not due for a finished or cleared list", () {
    for (final statuses in [
      [TodoStatus.completed],
      <TodoStatus>[],
    ]) {
      expect(due([_list(statuses), ..._exchanges(3)]), isNull);
    }
  });

  test("a peer's list and reminder leave mine due", () {
    final log = [
      _list([TodoStatus.pending]),
      ..._exchanges(2),
      _list([TodoStatus.pending], author: "@scout"),
      _reminder("scout"),
    ];
    expect(due(log), isNotNull);
    expect(due(log, "scout"), isNull);
  });

  test("a later turn reads the whole list, a stop only what is left", () {
    const reminder = TodoReminder(_open);
    expect(
      systemNotificationBody(reminder.atOpening),
      allOf(contains("[x] first"), contains("[ ] second")),
    );
    expect(
      systemNotificationBody(reminder.atStop),
      allOf(isNot(contains("first")), contains("- second")),
    );
  });

  test("both put the user's words before carrying on", () {
    const reminder = TodoReminder(_open);
    for (final text in [reminder.atOpening, reminder.atStop]) {
      final body = systemNotificationBody(text);
      expect(
        body.indexOf("user's own words come before"),
        allOf(isNonNegative, lessThan(body.indexOf("carry on"))),
      );
    }
  });
}
