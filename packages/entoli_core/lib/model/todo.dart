import "models.dart";
import "plan.dart" show PlanTaskStatus;
import "prompt_library.dart" show nameOf;
import "tool_arg.dart";

const todoToolName = "todo";

/// Where one step of a [TodoList] stands; the wire names are Claude Code's
/// `TodoWrite`'s, the shape models are most often trained on.
enum TodoStatus {
  pending("pending"),
  inProgress("in_progress"),
  completed("completed");

  const TodoStatus(this.wire);

  final String wire;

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

class TodoItem {
  const TodoItem(this.content, this.status);

  final String content;
  final TodoStatus status;

  bool get finished => status == TodoStatus.completed;
}

/// The model's checklist for the work, as its newest `todo` call wrote it;
/// it lives in the conversation log, and being the chat's stands until a
/// newer call replaces it or an empty one clears it.
class TodoList {
  const TodoList(this.items);

  final List<TodoItem> items;

  /// The list a call's arguments hold, or null where they are not one: not a
  /// `todos` array of `{content, status}`, a step with no words, or an
  /// unknown status.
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

  /// The newest list [messages] hold, read back from the newest reply (a call
  /// that was refused wrote nothing); [viewer] keeps to that participant's or
  /// an unowned list, null taking the newest whoever wrote it.
  static TodoList? latestIn(Iterable<Message> messages, {String? viewer}) {
    // Not copied where it can be helped: the strip asks on every rebuild.
    final held = messages is List<Message> ? messages : messages.toList();
    for (var i = held.length - 1; i >= 0; i--) {
      if (lastOf(held[i], viewer: viewer) case final list?) return list;
    }
    return null;
  }

  /// The newest list [message] holds, or null where it made no `todo` call
  /// that ran; [viewer] is [latestIn]'s.
  static TodoList? lastOf(Message message, {String? viewer}) {
    final author = nameOf(message.author);
    if (viewer != null && author != null && author != viewer) return null;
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

  /// Why the model's list cannot stand, or null where it can; one step in
  /// progress at a time keeps a step from being passed over unmarked.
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

  TodoItem? get current => _going.firstOrNull;

  List<TodoItem> get unfinished => [
    for (final item in items)
      if (!item.finished) item,
  ];

  /// The list as the model reads it back, so the next step is in the newest
  /// part of its context.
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

  /// [carried] while tasks are still open: a finished list is not state the
  /// summary has to carry.
  String? get carriedIfOpen => unfinished.isEmpty ? null : carried;
}

extension ChatTodos on Chat {
  /// The task list the chat shows: the newest, whoever wrote it.
  TodoList? get todos => TodoList.latestIn(messages);
}
