import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/ask.dart";
import "../../model/cards/plan_card.dart";
import "../../model/l10n/translation.dart";
import "../../model/log.dart";
import "../../model/models.dart";
import "../../model/plan.dart";
import "../../model/shell.dart";
import "../../model/system_notification.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "../../model/artifact.dart" show artifactToolName;
import "agent_tool.dart";
import "ask_tool.dart";
import "file_tools.dart" show gatedFileRun;
import "turn.dart";

/// The plan tools, over a `PLAN.md` in the chat's own workspace. Named in
/// `packages/entoli_core/lib/model/plan.dart` beside the parser, the way
/// `artifactToolName` is.
///
/// The file is the model's own writing: the tools are line edits over it,
/// written through `fs` directly rather than `edit` — an `edit` against them
/// would be two writers on one file. The trio rides the floor beside the file
/// tools, so a device with no shell has them; a sub-agent does not.
abstract class _PlanTool extends AgentTool {
  _PlanTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.plan;

  @override
  bool get offered => !offer.oneShot;
}

/// Where [turn]'s plan is; the one reader the plan tools and the agent share.
String planPath(Turn turn) => p.join(turn.workspace, planFileName);

Future<String?> readPlan(Turn turn) async {
  final file = turn.fs.file(planPath(turn));
  if (!file.existsSync()) return null;
  return file.readAsString();
}

/// [readPlan], where a file that will not read is logged and no plan: a stop
/// or a classifier reads it on the turn's way through, not to fail the turn.
Future<String?> readPlanForStop(Turn turn) =>
    readPlan(turn).catchError((Object e) {
      logFailure("agent", "plan unreadable", "$e");
      return null;
    });

/// What the plan makes of a reply that stopped: the tasks its tasks-left note
/// names, and whether the plan holds the floor against the goal's reviewer.
/// Paused holds the floor with no note to send; an active plan with tasks
/// open does both; a plan with no record sends a note only while a task is in
/// progress and lets the reviewer look; a done or cleared plan does neither.
final class PlanStop {
  const PlanStop._(this._open, {this.holdsTheFloor = false});

  /// Nothing open: the stop is the goal reviewer's to decide.
  static const none = PlanStop._([]);

  /// What [turn]'s plan makes of a stop, from its state and `PLAN.md`, read
  /// once for both the note and the reviewer's gate. The state is read again
  /// after the file, so a pause or clear that landed meanwhile stands.
  static Future<PlanStop> read(Turn turn) async {
    // A paused plan waits on the user, and one that is neither active nor
    // paused is done or cleared: neither reads the file.
    PlanStop? settled(PlanState? state) => switch (state) {
      PlanState(isPaused: true) => const PlanStop._([], holdsTheFloor: true),
      final other? when !other.isActive => PlanStop.none,
      _ => null,
    };
    if (settled(turn.planState) case final done?) return done;
    final plan = await readPlanForStop(turn);
    final after = turn.planState;
    if (settled(after) case final done?) return done;
    final tasks = planTasksFrom(plan);
    final open = [
      for (final t in tasks)
        if (t.status != PlanTaskStatus.done) t.label,
    ];
    // A plan with a record carries on while any task is open; one with no
    // record — written before records existed, or without Go — only while a
    // task is in progress, as it always was, and leaves the goal to review.
    if (open.isEmpty ||
        (after == null &&
            !tasks.any((t) => t.status == PlanTaskStatus.inProgress))) {
      return PlanStop.none;
    }
    return PlanStop._(open, holdsTheFloor: after != null);
  }

  /// The tasks still open, as the note names them: "2. Check the log".
  final List<String> _open;

  /// Whether the plan holds the floor: the goal's reviewer is not asked.
  final bool holdsTheFloor;

  /// The note the model is told when it stops with tasks left, or null when
  /// none are open.
  String? note(ToolOffer offer) => _open.isEmpty
      ? null
      : systemNotification([
          "The approved plan still has ${_open.length} task(s) not done:",
          ..._open,
          "Carry on with the work. "
              "${AskTool(offer).handed ? "If you are blocked or need a decision, ask the user with $askToolName; if" : "If"} "
              "a task turned out unnecessary, mark it done and say why.",
        ]);
}

/// What a plan tool says when there is nothing to work from, or null where
/// the file is there with tasks in it.
String? _planMissing(String? plan) {
  if (plan == null) {
    return "There is no $planFileName in the workspace yet. Record the "
        "first task with $planAddToolName.";
  }
  return planTasksFrom(plan).isEmpty
      ? "$planFileName holds no tasks. Add them with $planAddToolName."
      : null;
}

String? _planFragment(AgentTool tool) => sharedFragment(tool, [
  PlanAddTool(tool.offer),
  PlanNextTool(tool.offer),
  PlanDoneTool(tool.offer),
], "to work through a plan ($planFileName in the workspace)");

/// Record a task. One call per task, in the order the work goes, so the plan
/// reads as an order rather than a heap.
class PlanAddTool extends _PlanTool {
  PlanAddTool(super.offer);

  @override
  String get name => planAddToolName;

  @override
  String? get fragment => _planFragment(this);

  @override
  String get description =>
      "Add one task to the plan ($planFileName in the "
      "workspace). One call per task, in the order the work goes. The user "
      "reads every task and its details before approving, and "
      "$planNextToolName hands the details back when the task is taken, so "
      "write them to be worked from: the approach, the files or parts "
      "touched, decisions and risks, and how the result will be checked.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "task": {
        "type": "string",
        "description": "The task's title, one line — what will be done.",
      },
      "details": {
        "type": "string",
        "description":
            "The plan for this task, in markdown: how it will "
            "be done, what it touches, and how it will be verified.",
      },
      "section": {
        "type": "string",
        "description":
            "Optional heading to file it under. Tasks without "
            "one go under \"$planDefaultSection\".",
      },
    },
    "required": ["task", "details"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final task = stringArg(call.argumentsJson, "task");
    if (task == null) {
      yield* toolRejected(
        call,
        'The $planAddToolName tool takes {"task": "..."}; that argument '
        "was missing.",
      );
      return;
    }
    final details = stringArg(call.argumentsJson, "details");
    if (details == null) {
      yield* toolRejected(
        call,
        'The $planAddToolName tool takes {"task": "...", "details": "..."}; '
        "the details were missing. Write the plan for this task: how it "
        "will be done, what it touches, and how it will be verified.",
      );
      return;
    }
    final section = stringArg(call.argumentsJson, "section");
    yield toolCalled(call, task);
    final path = planPath(turn);
    yield* gatedFileRun(turn, call, path, planAddToolName, () async {
      final updated = planAddTask(
        await readPlan(turn),
        task,
        section: section,
        details: details,
      );
      await turn.fs.file(path).writeAsString(updated);
      return ShellResult(
        returnCode: 0,
        output: planAddResult(task, planProgress(updated)),
      );
    });
  }
}

/// Take the next task. The mark in the file is the fact; the result is what the
/// model says it is working on. Nothing to take is the answer, not a failure:
/// the plan being finished is exactly when the model calls present_plan.
class PlanNextTool extends _PlanTool {
  PlanNextTool(super.offer);

  @override
  String get name => planNextToolName;

  @override
  String get description =>
      "Take the next pending task of the plan and mark "
      "it as being worked on, answering its number and its plan. Only needed "
      "to pick a plan back up: Go and $planDoneToolName already take the "
      "next task. \"All tasks done.\" when nothing is left.";

  @override
  Map<String, dynamic> get schema => const {"type": "object", "properties": {}};

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    yield toolCalled(call);
    final plan = await readPlan(turn);
    final missing = _planMissing(plan);
    final next = planNext(plan);
    if (next == null) {
      yield toolOk(call, missing ?? "All tasks done.");
      return;
    }
    yield toolOk(call, await _take(turn, plan!, next));
  }
}

/// Mark [task] of [plan] in progress, write the plan, and answer with the
/// task's own plan. Every way a task is taken — `plan_next`, Go, and
/// `plan_done` going on to the next — comes through here. The index came from
/// the text just read, so the mark cannot miss.
Future<String> _take(Turn turn, String plan, PlanTask task) async {
  final marked = planMark(plan, task.index, PlanTaskStatus.inProgress)!;
  await turn.fs.file(planPath(turn)).writeAsString(marked);
  return planNextResult(task, planProgress(marked));
}

/// The next task, where [plan] has none under way to finish first.
PlanTask? _nextToTake(String plan) =>
    planInProgress(plan) == null ? planNext(plan) : null;

/// Finish a task: by number or by enough of its text to identify it.
/// Ambiguous is refused with the candidates, not guessed.
class PlanDoneTool extends _PlanTool {
  PlanDoneTool(super.offer);

  @override
  String get name => planDoneToolName;

  @override
  String get description =>
      "Mark a task of the plan done: by number, or by naming enough of the "
      "task's text to identify it. Takes the next task in the same call and "
      "answers its plan, so go straight on to it.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "task": {
        "type": "string",
        "description": "The task's number, or the start of its text.",
      },
    },
    "required": ["task"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final task = stringArg(call.argumentsJson, "task");
    if (task == null) {
      yield* toolRejected(
        call,
        'The $planDoneToolName tool takes {"task": "..."} — the task\'s '
        "number, or the start of its text; that argument was missing.",
      );
      return;
    }
    yield toolCalled(call, task);
    final plan = await readPlan(turn);
    final missing = _planMissing(plan);
    if (missing != null) {
      yield toolFailed(call, missing);
      return;
    }
    final found = planFind(plan, task);
    if (found == null) {
      final candidates = planCandidates(
        plan,
        task,
      ).map((t) => t.label).toList();
      yield toolFailed(
        call,
        candidates.isEmpty
            ? "No task matches \"$task\". Read $planFileName for the "
                  "tasks and their numbers."
            : "\"$task\" matches more than one task: ${candidates.join("; ")}. "
                  "Name it by number, or by more of its text.",
      );
      return;
    }
    // The index came from the text just read, so the mark cannot miss.
    final marked = planMark(plan, found.index, PlanTaskStatus.done)!;
    final progress = planProgress(marked);
    final done = planDoneResult(found, progress);
    // The next task is taken in the same call and its plan handed back, so
    // working through a plan costs one call per task rather than two.
    final next = _nextToTake(marked);
    if (next != null) {
      yield toolOk(
        call,
        "$done\n\nNow taken — ${await _take(turn, marked, next)}",
      );
      return;
    }
    await turn.fs.file(planPath(turn)).writeAsString(marked);
    final allDone = progress.$1 == progress.$2;
    // The last task ends the plan; the room writes that after the reply.
    if (allDone) {
      yield const PlanEvent(PlanChange.done, reason: "All tasks done.");
    }
    yield toolOk(call, allDone ? "$done\n\nAll tasks done." : done);
  }
}

/// The plan, put to the user: the chat draws the call as the plan itself, and
/// the Go / changes question sits under it — one call, so the model cannot
/// show the plan without asking about it. It parks the turn on the panel's
/// answer, so it rides `ask`.
class PresentPlanTool extends AgentTool {
  PresentPlanTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.plan;

  @override
  String get name => presentPlanToolName;

  @override
  bool get offered => offer.caps.ask;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.presentingThePlan);

  @override
  String get fragment =>
      "`$presentPlanToolName` to put the plan to the user for approval";

  @override
  String get description =>
      "Present the plan for approval when the last "
      "task is recorded. The chat shows every task with its details, then "
      "asks the user: Go, or type the changes they want. Do not start "
      "executing until the answer is Go; on changes, revise the plan as they "
      "asked and call this again. It publishes nothing{{#$artifactToolName}}: "
      "where a diagram would explain the plan better than prose, publish one "
      "with `$artifactToolName` first{{/$artifactToolName}}.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "title": {
        "type": "string",
        "description":
            "A short title for the plan, shown in the chat and "
            "on the question.",
      },
    },
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final args = presentPlanArgsFrom(call.argumentsJson);
    if (args == null) {
      yield* toolRejected(
        call,
        'The $presentPlanToolName tool takes no required arguments; "title" '
        "is an optional string.",
      );
      return;
    }
    // Read before the call is reported, so the card it carries is the plan as
    // it stands now: a later edit to `PLAN.md` leaves what was put to the user
    // as it was.
    final plan = await readPlan(turn);
    final missing = _planMissing(plan);
    yield missing != null
        ? toolCalled(call, args.title ?? planFileName)
        : toolCalledWithCard(
            call,
            args.title ?? planFileName,
            PlanCard(title: args.title, plan: plan!).card,
          );
    if (missing != null) {
      yield toolFailed(call, missing);
      return;
    }
    // Emitted before it is awaited, like an approval: the panel is where the
    // verdict comes from. The verdict is then the tool's result, so the model
    // reads it as the outcome of presenting rather than as the user's prose.
    // The questions ride as the request's document, since the call's own
    // arguments name a title, not a question.
    final request = AskRequest(
      id: call.id,
      questions: [PlanApproval(args.title)],
      argumentsJson: planApprovalQuestionsJson(args.title),
    );
    yield QuestionRequestEvent(request);
    final answers = await turn.answer(request);
    final verdict = planVerdict(answers.firstOrNull);
    // Go takes the first task, so the work starts from what was approved
    // with no call spent asking for it. Go also activates the plan: the room
    // records it after the reply, and the turn reads it at its next stop. The
    // event goes after the first task is taken, so a failed write leaves no
    // plan.
    final go = answers.firstOrNull == "go";
    final first = go ? _nextToTake(plan!) : null;
    final taken = first == null ? null : await _take(turn, plan!, first);
    if (go) yield PlanEvent(PlanChange.activated, title: args.title);
    yield toolOk(
      call,
      taken == null ? verdict : "$verdict\n\nNow taken — $taken",
    );
  }
}
