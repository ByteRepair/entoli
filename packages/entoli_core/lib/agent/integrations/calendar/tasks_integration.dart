import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";
import "calendar_integration.dart";

/// Under the calendar, since the stores that keep tasks are the calendar's
/// — EventKit's reminders, Evolution's task lists — but a switch of its own:
/// on Apple it is a permission of its own, and Android keeps no tasks.
final tasksKind = IntegrationKind(
  id: "tasks",
  label: Phrase((tr) => tr.catalog.tasks),
  description: Phrase((tr) => tr.catalog.letsTheAgentReadYour),
  parent: calendarKind,
);

class TaskList {
  const TaskList({
    required this.id,
    required this.title,
    this.account,
    required this.writable,
  });

  final String id;
  final String title;
  final String? account;
  final bool writable;

  Map<String, Object> toJson() => {
    "id": id,
    "title": title,
    "account": ?account,
    "writable": writable,
  };
}

enum TaskPriority { none, low, medium, high }

/// When a task is due: a day, or a time on it.
class TaskDue {
  const TaskDue(this.at, {required this.hasTime});

  final DateTime at;
  final bool hasTime;

  String get wire => hasTime ? wireTime(at) : wireDate(at);
}

class TaskItem {
  const TaskItem({
    required this.id,
    required this.listId,
    required this.title,
    this.notes,
    this.due,
    required this.completed,
    this.priority = TaskPriority.none,
  });

  final String id;
  final String listId;
  final String title;
  final String? notes;
  final TaskDue? due;
  final bool completed;
  final TaskPriority priority;

  bool mentions(String text) {
    final needle = text.toLowerCase();
    return title.toLowerCase().contains(needle) ||
        (notes?.toLowerCase().contains(needle) ?? false);
  }

  Map<String, Object> toJson() => {
    "id": id,
    "list": listId,
    "title": title,
    "notes": ?notes,
    "due": ?due?.wire,
    "completed": completed,
    if (priority != TaskPriority.none) "priority": priority.name,
  };
}

/// What a task is made with, or what changes of one: a field left null is
/// left as it is.
class TaskFields {
  const TaskFields({
    this.listId,
    this.title,
    this.notes,
    this.due,
    this.clearDue = false,
    this.completed,
    this.priority,
  });

  final String? listId;
  final String? title;
  final String? notes;
  final TaskDue? due;

  /// Takes the due date away, which a null [due] does not.
  final bool clearDue;
  final bool? completed;
  final TaskPriority? priority;
}

/// The device's to-do lists, read by the agent and, once the user approves
/// each change, written.
abstract class TasksIntegration extends Integration {
  @override
  IntegrationKind get kind => tasksKind;

  Future<List<TaskList>> lists();

  Future<List<TaskItem>> tasks({required bool includeCompleted});

  /// The task [id] names; throws where there is none.
  Future<TaskItem> task(String id);

  /// Makes a task; [fields] names at least its title.
  Future<TaskItem> create(TaskFields fields);

  Future<TaskItem> update(String id, TaskFields fields);

  Future<void> delete(String id);

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    TasksGetTool(offer, this),
    TasksSaveTool(offer, this),
    TasksDeleteTool(offer, this),
  ];
}

typedef TaskQuery = ({Set<String> lists, bool includeCompleted, String? text});

class TasksGetTool extends IntegrationCallTool<TaskQuery> {
  TasksGetTool(super.offer, this.integration);

  static const _limit = 200;

  @override
  final TasksIntegration integration;

  @override
  String get name => "tasks_get";

  @override
  Phrase? get runningLabel => Phrase((tr) => tr.transcript.readingTheTasks);

  @override
  String get failure => "The tasks could not be read";

  @override
  String get fragment => "`tasks_get` and the task tools for the user's to-dos";

  @override
  String get description =>
      "Read the user's to-do lists and the tasks on them; open tasks only "
      "unless `include_completed`.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "lists": {
        "type": "array",
        "items": {"type": "string"},
        "description": "Only these list ids.",
      },
      "include_completed": {"type": "boolean"},
      "query": {
        "type": "string",
        "description": "Only tasks whose title or notes say this.",
      },
    },
  };

  @override
  TaskQuery parse(ToolArgs args) => (
    lists: args.strings("lists").toSet(),
    includeCompleted: args.boolean("include_completed") ?? false,
    text: args.string("query"),
  );

  @override
  Future<Object?> perform(TaskQuery request) async {
    final lists = await integration.lists();
    final tasks = [
      for (final task in await integration.tasks(
        includeCompleted: request.includeCompleted,
      ))
        if ((request.lists.isEmpty || request.lists.contains(task.listId)) &&
            (request.text == null || task.mentions(request.text!)))
          task,
    ];
    return {
      "lists": [for (final list in lists) list.toJson()],
      "tasks": [for (final task in tasks.take(_limit)) task.toJson()],
      if (tasks.length > _limit)
        "note": "${tasks.length - _limit} more; narrow by list or query.",
    };
  }
}

typedef TaskSave = ({String? id, TaskFields fields});

/// Adds a task, or changes one when given its id: completing one is a
/// change like any other.
class TasksSaveTool extends IntegrationCallTool<TaskSave> {
  TasksSaveTool(super.offer, this.integration);

  @override
  final TasksIntegration integration;

  @override
  String get name => "tasks_save";

  @override
  bool get changes => true;

  @override
  String get failure => "The task could not be saved";

  @override
  String get description =>
      "Add a task to the user's to-do list, or change one by its `id` from "
      "`tasks_get`, where only the fields given change: `completed: true` "
      "ticks it off. A new task needs `title`; without `list` it goes in the "
      "default one. `due` is a date, or an ISO 8601 time; `null` clears it.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string", "description": "The task to change."},
      "title": {"type": "string"},
      "list": {"type": "string", "description": "A list id."},
      "notes": {"type": "string"},
      "due": {
        "type": ["string", "null"],
      },
      "completed": {"type": "boolean"},
      "priority": {
        "type": "string",
        "enum": [for (final priority in TaskPriority.values) priority.name],
      },
    },
  };

  @override
  TaskSave parse(ToolArgs args) {
    final id = args.string("id");
    final title = args.string("title");
    if (id == null && title == null) {
      throw const ToolArgError("A new task needs `title`.");
    }
    final dueText = args.string("due");
    final due = args.time("due");
    return (
      id: id,
      fields: TaskFields(
        listId: args.string("list"),
        title: title,
        notes: args.string("notes"),
        due: due == null ? null : TaskDue(due, hasTime: dueText!.contains("T")),
        clearDue: args.named("due") && dueText == null,
        completed: args.boolean("completed"),
        priority: args.choice("priority", TaskPriority.values),
      ),
    );
  }

  @override
  Future<String> describe(TaskSave request) async {
    final id = request.id;
    if (id == null) return "Add “${request.fields.title}”";
    final task = await integration.task(id);
    return request.fields.completed == true
        ? "Complete “${task.title}”"
        : "Change “${task.title}”";
  }

  @override
  Future<Object?> perform(TaskSave request) async {
    final id = request.id;
    final task = id == null
        ? await integration.create(request.fields)
        : await integration.update(id, request.fields);
    return task.toJson();
  }
}

class TasksDeleteTool extends IntegrationCallTool<String> {
  TasksDeleteTool(super.offer, this.integration);

  @override
  final TasksIntegration integration;

  @override
  String get name => "tasks_delete";

  @override
  bool get changes => true;

  @override
  String get failure => "The task could not be deleted";

  @override
  String get description =>
      "Delete a task by its `id` from `tasks_get`. To tick one off, use "
      "`tasks_save` with `completed: true` instead.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string"},
    },
    "required": ["id"],
  };

  @override
  String parse(ToolArgs args) => args.requireString("id");

  @override
  Future<String> describe(String request) async =>
      "Delete “${(await integration.task(request)).title}”";

  @override
  Future<Object?> perform(String request) async {
    await integration.delete(request);
    return "Deleted.";
  }
}
