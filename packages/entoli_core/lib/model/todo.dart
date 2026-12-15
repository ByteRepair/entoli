import "models.dart";
import "plan.dart" show PlanTaskStatus;
import "prompt_library.dart" show nameOf;
import "system_notification.dart";
import "tool_arg.dart";

const todoToolName = "todo";

/// What the app's reminder about the task list opens with: the stop nudge
/// and the reminder a later turn is handed say it the same way, so the log's
/// reader knows a reminder by its opening.
const todoReminderLead = "Your task list still has";

/// How many messages the log must gain after the list was last touched, or
/// last reminded of, before the next turn opening is handed the reminder
/// again. Read off the log rather than counted: no state of its own to keep
/// level across a reload.
const todoReminderGap = 6;

/// What the app tells the model to do about a list left open: the stop nudge
/// and the reminder a later turn is handed say it the same way.
const todoCarryOn =
    "Carry on with them. If one turned out unnecessary, drop it from the "
    "list; if the work they track is over, clear it with an empty one";

/// Where one step of a [TodoList] stands. The wire names are Claude Code's
/// `TodoWrite`'s, the shape models are most often trained on.
enum TodoStatus {
  pending("pending"),
  inProgress("in_progress"),
  completed("completed");

  const TodoStatus(this.wire);

  final String wire;

  /// The plan's state it is drawn as.
  PlanTaskStatus get asPlan => switch (this) {
    pending => PlanTaskStatus.pending,
    inProgress => PlanTaskStatus.inProgress,
    completed => PlanTaskStatus.done,
  };

  static TodoStatus? fromWire(Object? value) {
    for (final status in values) {
      if (status.wire == value) return status;
    }
    return null;
  }
}

/// One step: a line saying what it is, and where it stands.
class TodoItem {
  const TodoItem(this.content, this.status);

  final String content;
  final TodoStatus status;

  bool get finished => status == TodoStatus.completed;
}

/// The model's checklist for the work, as its newest `todo` call wrote it.
/// Every call sends the whole list, so the newest call is the list and
/// nothing else is kept: the conversation log is where it lives, a rewind
/// takes it back with the message, and a mirror has it with the reply.
///
/// It is the chat's list rather than a turn's: a reply that ends with tasks
/// left leaves them for the next turn to carry on, and the newest call
/// anywhere in the log is the list until a newer one replaces it or an empty
/// one clears it. A finished list is still a list — it says the work ended
/// where it did — so clearing it is the model's to do, not a turn boundary's.
class TodoList {
  const TodoList(this.items);

  final List<TodoItem> items;

  /// The list a call's arguments hold, or null where they are not one: not
  /// an object with a `todos` array of `{content, status}`, a step with no
  /// words, or a status the tool does not know.
  static TodoList? parse(String? argumentsJson) {
    final todos = decodeArgs(argumentsJson)?["todos"];
    if (todos is! List) return null;
    final items = <TodoItem>[];
    for (final todo in todos) {
      if (todo is! Map) return null;
      final content = todo["content"];
      final status = TodoStatus.fromWire(todo["status"]);
      if (content is! String || content.trim().isEmpty || status == null) {
        return null;
      }
      items.add(TodoItem(content.trim(), status));
    }
    return TodoList(items);
  }

  /// The newest list [messages] hold: the last `todo` call that ran, read
  /// back from the newest reply. A call that was refused wrote nothing.
  ///
  /// [viewer] keeps to the lists that participant wrote, a peer's list being
  /// the peer's work rather than this turn's to finish; null takes the newest
  /// whoever wrote it, which is what the chat shows. A message with no author
  /// is everyone's, as the projection words one.
  ///
  /// Walked from the end without copying: this is read on every rebuild of the
  /// strip and on every turn that opens.
  static TodoList? latestIn(Iterable<Message> messages, {String? viewer}) {
    final held = messages is List<Message> ? messages : messages.toList();
    for (var i = held.length - 1; i >= 0; i--) {
      final message = held[i];
      if (!_writtenFor(message, viewer)) continue;
      if (lastOf(message) case final list?) return list;
    }
    return null;
  }

  /// The newest list [message] holds, or null where it made no `todo` call
  /// that ran.
  static TodoList? lastOf(Message message) {
    Map<String, ToolResult>? results;
    for (final part in message.parts.reversed) {
      if (part case ToolCallPart(
        :final toolCall,
      ) when toolCall.name == todoToolName) {
        results ??= message.toolResults;
        if ((results[toolCall.id]?.returnCode ?? 0) != 0) continue;
        if (parse(toolCall.argumentsJson) case final list?) return list;
      }
    }
    return null;
  }

  /// Why the model's list cannot stand, or null where it can. One step at a
  /// time is the rule that keeps a step from being passed over unmarked.
  String? get problem {
    final going = _going;
    if (going.length > 1) {
      return "Only one task may be in_progress at a time, and ${going.length} "
          "are. Mark the ones you are not working on now as pending.";
    }
    return null;
  }

  Iterable<TodoItem> get _going =>
      items.where((i) => i.status == TodoStatus.inProgress);

  bool get isEmpty => items.isEmpty;

  bool get allDone => done == items.length;

  int get done => items.where((i) => i.finished).length;

  /// The step under way, where one is.
  TodoItem? get current => _going.firstOrNull;

  List<TodoItem> get unfinished => [
    for (final item in items)
      if (!item.finished) item,
  ];

  /// The list as the model reads it back: what is under way and what is
  /// left, so the next step is in the newest part of its context.
  String get summary {
    if (isEmpty) return "The task list is cleared.";
    if (allDone) return "All ${items.length} tasks are done.";
    final pending = [
      for (final item in items)
        if (item.status == TodoStatus.pending) "- ${item.content}",
    ];
    return [
      "$done of ${items.length} tasks done.",
      if (current case final c?) "In progress: ${c.content}",
      if (pending.isNotEmpty) ...["Left:", ...pending],
    ].join("\n");
  }

  /// The list as it ends a compaction summary that swallowed it.
  String get carried =>
      "Your task list, as you last wrote it with `$todoToolName`:\n$summary";
}

/// Whether [message]'s list is [viewer]'s to work from: their own reply, or
/// one with no author at all, which is everyone's. Null takes anything.
bool _writtenFor(Message message, String? viewer) {
  if (viewer == null) return true;
  final author = nameOf(message.author);
  return author == null || author == viewer;
}

/// The app's reminder that [list] still has work open, as the model reads it:
/// the whole list with its marks, so what is done and what is left sit in the
/// newest part of its context.
String todoReminderNotification(TodoList list) => systemNotification([
  "$todoReminderLead ${list.unfinished.length} task(s) not completed:",
  for (final item in list.items)
    "${item.finished ? "[x]" : "[ ]"} ${item.content}",
  "$todoCarryOn.",
]);

/// Whether [message] is the app's reminder about a task list: a system-role
/// notification opening with [todoReminderLead].
bool isTodoReminder(Message message) {
  if (message.role != MessageRole.system) return false;
  final text = message.plainText;
  return isSystemNotification(text) &&
      systemNotificationBody(text).startsWith(todoReminderLead);
}

/// The reminder due to [viewer]'s task list as a turn opens: their newest
/// list where it still has tasks open and [todoReminderGap] messages have
/// gone by since the newer of that write and the last reminder about it;
/// null where none is due. Read off the log in one pass — nothing is counted
/// beside it, so a reload answers the same.
TodoList? dueTodoReminder(List<Message> messages, String? viewer) {
  // Fewer messages than the gap holds cannot have one due.
  if (messages.length <= todoReminderGap) return null;
  int? remindedAt;
  for (var at = messages.length - 1; at >= 0; at--) {
    final message = messages[at];
    if (_writtenFor(message, viewer)) {
      if (TodoList.lastOf(message) case final list?) {
        if (list.unfinished.isEmpty) return null;
        final mark = remindedAt ?? at;
        return messages.length - 1 - mark >= todoReminderGap ? list : null;
      }
    }
    if (remindedAt == null &&
        isTodoReminder(message) &&
        noticeFor(message, viewer)) {
      // Nothing older can move the mark, so a fresh reminder means none is
      // due at all.
      if (messages.length - 1 - at < todoReminderGap) return null;
      remindedAt = at;
    }
  }
  return null;
}

extension ChatTodos on Chat {
  /// The task list the chat shows: the newest one its log holds, whoever
  /// wrote it and however many turns ago — until a newer call replaces it, an
  /// empty one clears it, or a rewind takes it away with its message.
  TodoList? get todos => TodoList.latestIn(messages);
}
