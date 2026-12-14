import "../../model/agent_backend.dart";
import "../../model/plan.dart" show planDoneToolName;
import "../../model/system_notification.dart";
import "../../model/todo.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// The chat's checklist: the whole list in every call, and the list read back
/// as the result. What it is for is the model's own attention as much as the
/// user's view — each call puts what is left in the newest part of the
/// context, and the list outlives the reply that wrote it — so the result
/// repeats it rather than saying "ok".
///
/// It is the plan's light half: no approval, no details, no file. An approved
/// plan is worked through with `plan_done` instead, and the description says
/// so, so the two never track the same work.
class TodoTool extends AgentTool {
  TodoTool(super.offer);

  @override
  String get name => todoToolName;

  @override
  ToolGroup get group => ToolGroup.plan;

  @override
  bool get offered => !offer.oneShot;

  @override
  String get fragment =>
      "`$todoToolName` to break the work into steps the user can follow "
      "along with";

  @override
  String get description =>
      "Break the work down into steps the user can follow along with, and "
      "keep the list current: the user watches it, and each call hands you "
      "back what is left. Write one when the work runs past a couple of "
      "calls — not for a question you can answer in one, or a single edit. "
      "Send the whole list every time: write it before you start, mark a "
      "task in_progress before you begin it (only one at a time) and "
      "completed as soon as it is done, and add or drop tasks as the work "
      "changes. Finish every task or, if you stop with tasks left, say in "
      "your reply which and why. Under an approved plan, use "
      "$planDoneToolName instead.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "todos": {
        "type": "array",
        "description": "The whole list, in the order the work goes.",
        "items": {
          "type": "object",
          "properties": {
            "content": {
              "type": "string",
              "description":
                  "The task, as a short imperative: \"Run the widget tests\".",
            },
            "status": {
              "type": "string",
              "enum": [for (final s in TodoStatus.values) s.wire],
            },
          },
          "required": ["content", "status"],
        },
      },
    },
    "required": ["todos"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final list = TodoList.parse(call.argumentsJson);
    if (list == null) {
      yield* toolRejected(
        call,
        'The $todoToolName tool takes {"todos": [{"content": "...", '
        '"status": "pending" | "in_progress" | "completed"}, ...]}, every '
        "task with words in it.",
      );
      return;
    }
    yield toolCalled(call, list.current?.content);
    if (list.problem case final problem?) {
      yield toolFailed(call, problem);
      return;
    }
    turn.todos = list;
    yield toolOk(call, list.summary);
  }

  /// A turn that stops with the list unfinished is told so, once: a stop
  /// after the reminder is taken as meant. The list is the chat's, so a reply
  /// that carried on from an earlier one is told about what that left as much
  /// as about its own calls — a list nobody finished is still work in hand,
  /// and clearing it is how a turn says the user has moved on.
  @override
  int get stopNudges => 1;

  @override
  Future<String?> beforeStop(Turn turn) async {
    final left = turn.todos?.unfinished ?? const [];
    if (left.isEmpty) return null;
    return systemNotification([
      "Your task list still has ${left.length} task(s) not completed:",
      for (final item in left) "- ${item.content}",
      "Carry on with them. If one turned out unnecessary, drop it from the "
          "list; if the work they track is over, clear it with an empty one; "
          "if you are stopping with tasks left, say in your reply which and "
          "why.",
    ]);
  }
}
