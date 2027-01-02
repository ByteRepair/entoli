import "ask.dart";
import "l10n/translation.dart";
import "models.dart";
import "tool_arg.dart";
import "work.dart";

/// The tool names, here rather than beside the schemas so every reader that
/// recognises a call by name — the dispatch, a test, a sync peer, the chat
/// drawing a presented plan — reads this file, not the schema it was sent.
const planAddToolName = "plan_add";
const planNextToolName = "plan_next";
const planDoneToolName = "plan_done";
const presentPlanToolName = "present_plan";

/// Where a plan stands; only [active] is carried on at a stop. The tasks
/// themselves are `PLAN.md`'s; this is the lifecycle the user owns. [cleared]
/// is kept as a tombstone so a cleared plan is not mistaken for one never
/// started.
enum PlanStatus {
  active,
  paused,
  done,
  cleared;

  /// What the strip and the plan page call this state: "Plan paused".
  Phrase get label => switch (this) {
    PlanStatus.active => Phrase((tr) => tr.transcript.planActive),
    PlanStatus.paused => Phrase((tr) => tr.transcript.planPaused),
    PlanStatus.done => Phrase((tr) => tr.transcript.planDone),
    PlanStatus.cleared => Phrase((tr) => tr.transcript.planCleared),
  };
}

/// What a `plan` record moved the plan to, and what its row calls it; an
/// extension because the change enum lives in `models.dart`, under these.
extension PlanChangeLifecycle on PlanChange {
  /// Where this change leaves the plan, or null where it moved nothing.
  PlanStatus? get statusAfter => switch (this) {
    PlanChange.activated || PlanChange.resumed => PlanStatus.active,
    PlanChange.paused => PlanStatus.paused,
    PlanChange.done => PlanStatus.done,
    PlanChange.cleared => PlanStatus.cleared,
    // Nothing moved, so there is no status to leave it in; [PlanState.of]
    // reads this as no change.
    PlanChange.answered => null,
  };

  Phrase get label => switch (this) {
    PlanChange.activated => Phrase((tr) => tr.transcript.planStarted),
    PlanChange.resumed => Phrase((tr) => tr.transcript.planResumed),
    PlanChange.paused => PlanStatus.paused.label,
    PlanChange.done => PlanStatus.done.label,
    PlanChange.cleared => PlanStatus.cleared.label,
    PlanChange.answered => Phrase((tr) => tr.transcript.planAnswered),
  };
}

/// A chat's plan as it stands, the fold of the `plan` records on the thread
/// ([PlanState.of]), so a restart rebuilds it and a rewind takes it away.
class PlanState implements WorkState {
  const PlanState({this.title, this.status = PlanStatus.active, this.reason});

  /// The plan's title, from `present_plan`; null where none was named. Marks
  /// about another title move nothing.
  final String? title;

  final PlanStatus status;

  /// Why it stands where it does: the user pausing it, or the work ending.
  final String? reason;

  /// The plan [marks] leave: activation starts one, a clear ends it, and a
  /// mark about another title, or after a clear, moves nothing.
  static PlanState? of(Iterable<PlanMark> marks) {
    PlanState? state;
    for (final mark in marks) {
      if (!mark.change.changesWork) continue;
      final starts = mark.change.startsWork;
      if (!starts &&
          (state == null || state.isCleared || state.title != mark.title)) {
        continue;
      }
      final status = mark.change.statusAfter!;
      state = PlanState(
        title: mark.title,
        status: status,
        reason: status == PlanStatus.active ? null : mark.reason,
      );
    }
    return state;
  }

  @override
  bool get isActive => status == PlanStatus.active;

  bool get isPaused => status == PlanStatus.paused;

  bool get isCleared => status == PlanStatus.cleared;

  /// This plan while it stands, or null once cleared: a cleared plan's file is
  /// kept, and its commands answer as for none.
  PlanState? get live => isCleared ? null : this;

  /// Where the plan stands, in one line: "Plan active: Ship it".
  String headline(Translations tr) => tr.model.statusObjective(
    objective: title ?? tr.transcript.plan,
    status: status.label.said(tr),
  );

  /// Where a plan stands, as an answered row says it; none, and a cleared
  /// plan, answer as none.
  static String answerOf(PlanState? plan) {
    final live = plan?.live;
    return live == null ? "No plan is underway" : live.headline(englishWords);
  }

  @override
  bool operator ==(Object other) =>
      other is PlanState &&
      other.title == title &&
      other.status == status &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(title, status, reason);
}

extension ChatPlans on Chat {
  PlanState? get planState => PlanState.of(planMarks);
}

/// The chat's plan as a turn reaches it, read at every stop so a pause or a
/// clear mid-turn lands before the next nudge.
typedef PlanReader = PlanState? Function();

/// What the model reads in place of `/plan resume`; worded from the log by the
/// projection, so a reload and a resend read the same.
const planResumedText =
    "The user resumed the plan set earlier in this conversation. Carry on with "
    "its tasks in $planFileName until every one is done, calling "
    "$planDoneToolName as each is finished, and finish with a reply that shows "
    "what you checked.";

sealed class PlanCommand
    implements WorkCommand<PlanState, PlanChange, String?> {
  const PlanCommand();

  /// The command [arguments] names; a word that is not a verb shows where the
  /// plan stands, so a mistyped verb leaves a row rather than doing anything.
  static PlanCommand parse(String arguments) =>
      switch (arguments.trim().toLowerCase()) {
        "pause" => const PlanPause(),
        "resume" => const PlanResume(),
        final word when workClearWords.contains(word) => const PlanClear(),
        _ => const PlanShow(),
      };

  /// The message that sends this command — the inverse of [parse].
  @override
  String get text;

  @override
  String? get modelText => null;
}

class PlanShow extends PlanCommand {
  const PlanShow();

  @override
  String get text => "/plan";

  @override
  WorkStep<PlanChange, String?> onWork(PlanState? work) => const WorkAnswers();
}

class PlanPause extends PlanCommand {
  const PlanPause();

  @override
  String get text => "/plan pause";

  @override
  WorkStep<PlanChange, String?> onWork(PlanState? work) =>
      work != null && work.isActive
      ? WorkMoves(PlanChange.paused, (
          detail: work.title,
          reason: workPausedReason,
        ))
      : const WorkAnswers();
}

class PlanResume extends PlanCommand {
  const PlanResume();

  @override
  String get text => "/plan resume";

  @override
  String get modelText => planResumedText;

  /// Only a paused plan resumes: an active or finished one is answered.
  @override
  WorkStep<PlanChange, String?> onWork(PlanState? work) =>
      work != null && work.isPaused
      ? WorkStarts(PlanChange.resumed, (
          detail: work.title,
          reason: null,
        ), tooEarly: englishWords.transcript.waitBeforeResumingPlan)
      : const WorkAnswers();
}

/// `/plan clear`, and the words for it.
class PlanClear extends PlanCommand {
  const PlanClear();

  @override
  String get text => "/plan clear";

  @override
  WorkStep<PlanChange, String?> onWork(PlanState? work) => work == null
      ? const WorkAnswers()
      : WorkMoves(PlanChange.cleared, (detail: work.title, reason: null));
}

/// The calls that can have changed the plan by the time their result lands:
/// the plan tools, and the file tools the model edits `PLAN.md` with.
const _planWriters = {
  planAddToolName,
  planNextToolName,
  planDoneToolName,
  presentPlanToolName,
  "write",
  "edit",
};

/// How many results of [_planWriters] calls [messages] hold: a number that
/// moves whenever the plan may have, so a reader of the file across the sync
/// channel asks again on that and not on every part of a turn; a `bash` that
/// rewrote the file is missed until the next of these lands.
int planRevision(List<Message> messages) {
  final writers = {
    for (final message in messages)
      for (final part in message.parts)
        if (part case ToolCallPart(
          :final toolCall,
        ) when _planWriters.contains(toolCall.name))
          toolCall.id,
  };
  var revision = 0;
  for (final message in messages) {
    for (final part in message.parts) {
      if (part case ToolResultPart(
        :final result,
      ) when writers.contains(result.callId)) {
        revision++;
      }
    }
  }
  return revision;
}

/// Where the plan lives, relative to the chat's own workspace, so the model can
/// read and edit it around the tools.
const planFileName = "PLAN.md";

/// The section a task goes to when the model did not name one.
const planDefaultSection = "Tasks";

/// One task of the plan: its line, and the plan for it indented under that.
class PlanTask {
  const PlanTask({
    required this.index,
    required this.status,
    required this.text,
    this.details = "",
  });

  /// The task's number as the tools speak it: 1-based, in file order.
  final int index;

  final PlanTaskStatus status;
  final String text;

  /// How the task will be done, as markdown, dedented; empty where the task
  /// has none.
  final String details;

  /// The task as the model and the chat read it: "2. Check the log".
  String get label => "$index. $text";
}

enum PlanTaskStatus { pending, inProgress, done }

class PlanSection {
  const PlanSection(this.heading, this.tasks);
  final String heading;
  final List<PlanTask> tasks;
}

/// All compiled once: `_taskLine` runs once per line, and a parse runs several
/// times per tool call.
///
/// A task is a bullet at the start of a line; an indented line under it is its
/// details, not a task of its own.
final _bullet = RegExp(r"^[-*]\s+(.*)$");
final _marker = RegExp(r"^\[([ xX~])\]\s*(.*)$");
final _hashes = RegExp(r"^#+\s*");
final _indent = RegExp(r"^\s");

/// A task line's bullet and its marker where it has one; anchored, since a box
/// later in the text is the task's words, not its status.
final _taskHead = RegExp(r"^([-*]\s+)(?:\[[ xX~]\] ?)?");

/// How far a task's details are indented under its line: a markdown list
/// item's continuation.
const _detailIndent = "  ";

List<PlanSection> _sectionsFrom(String text) {
  final sections = <PlanSection>[];
  var heading = planDefaultSection;
  var tasks = <PlanTask>[];
  var index = 0;
  // The task being read and its detail lines, held until the next line that is
  // neither, since only then are the details known to be over.
  ({PlanTaskStatus status, String? text})? open;
  final details = <String>[];

  void closeTask() {
    if (open == null) return;
    tasks.add(
      PlanTask(
        index: ++index,
        status: open!.status,
        text: open!.text ?? "(untitled task)",
        details: _dedent(details),
      ),
    );
    open = null;
    details.clear();
  }

  void closeSection() {
    closeTask();
    if (tasks.isNotEmpty) sections.add(PlanSection(heading, tasks));
    tasks = [];
  }

  for (final line in text.split("\n")) {
    if (open != null && (line.trim().isEmpty || _indent.hasMatch(line))) {
      details.add(line);
      continue;
    }
    if (line.startsWith("#")) {
      closeSection();
      final named = line.replaceFirst(_hashes, "").trim();
      heading = named.isEmpty ? planDefaultSection : named;
      continue;
    }
    closeTask();
    open = _taskLine(line);
  }
  closeSection();
  return sections;
}

String _dedent(List<String> lines) => [
  for (final line in lines)
    line.startsWith(_detailIndent)
        ? line.substring(_detailIndent.length)
        : line.trimLeft(),
].join("\n").trim();

({PlanTaskStatus status, String? text})? _taskLine(String line) {
  final bullet = _bullet.firstMatch(line);
  if (bullet == null) return null;
  final rest = bullet.group(1)!.trimLeft();
  final marked = _marker.firstMatch(rest);
  if (marked != null) {
    final marker = marked.group(1)!;
    final status = switch (marker) {
      "x" || "X" => PlanTaskStatus.done,
      "~" => PlanTaskStatus.inProgress,
      _ => PlanTaskStatus.pending,
    };
    final text = marked.group(2)!.trim();
    return (status: status, text: text.isEmpty ? null : text);
  }
  // A bare bullet is a task somebody wrote before there was a marker for it.
  final plain = rest.trim();
  if (plain.isEmpty) return null;
  return (status: PlanTaskStatus.pending, text: plain);
}

/// A `PLAN.md`: the tasks a plan holds, and the line edits that move them. The
/// file is also the model's own writing — see "The plan (PLAN.md)" in
/// `packages/entoli_core/lib/agent/tools/AGENTS.md` — so reading it is liberal
/// and every edit rewrites one line, the rest of the file standing.
class PlanDocument {
  PlanDocument(this.text);

  /// No file yet: what the tools edit before the model has written one.
  static final empty = PlanDocument("");

  /// [text] as a chat's plan, or null where there is none to show: no file,
  /// or one that holds no tasks.
  static PlanDocument? of(String? text) {
    if (text == null) return null;
    final plan = PlanDocument(text);
    return plan.tasks.isEmpty ? null : plan;
  }

  /// The file's markdown, as `PLAN.md` holds it or as an edit just left it.
  final String text;

  /// The plan's tasks, grouped under the headings they sat under; liberal,
  /// because the file is also the model's own writing: a bare bullet counts as
  /// pending, a task before any heading sits under the default one, and a
  /// heading with no tasks under it is not a section.
  late final List<PlanSection> sections = _sectionsFrom(text);

  /// Every task, in the file's order — the numbering the tools speak.
  late final List<PlanTask> tasks = [
    for (final section in sections) ...section.tasks,
  ];

  /// How many tasks are done, of how many.
  late final (int done, int total) progress = (
    tasks.where((t) => t.status == PlanTaskStatus.done).length,
    tasks.length,
  );

  /// The first task not yet done, or null where every one is.
  PlanTask? get next => _first(PlanTaskStatus.pending);

  /// The first task being worked on, or null where none is.
  PlanTask? get inProgress => _first(PlanTaskStatus.inProgress);

  PlanTask? _first(PlanTaskStatus status) =>
      tasks.where((t) => t.status == status).firstOrNull;

  /// [task] as the model named it — a number or the start of the task's text —
  /// matched against the plan's tasks; null where nothing matches or several
  /// do, since the caller refuses rather than guesses.
  PlanTask? find(String task) {
    final trimmed = task.trim();
    if (trimmed.isEmpty) return null;
    final n = int.tryParse(trimmed);
    if (n != null) return n < 1 || n > tasks.length ? null : tasks[n - 1];
    final needle = trimmed.toLowerCase();
    final hits = tasks
        .where((t) => t.text.toLowerCase().startsWith(needle))
        .toList();
    return hits.length == 1 ? hits.single : null;
  }

  /// The tasks whose text holds [task], what a refusal names when [find]
  /// matched nothing, kept beside the matcher so the two cannot drift apart.
  List<PlanTask> candidates(String task) {
    final needle = task.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return tasks.where((t) => t.text.toLowerCase().contains(needle)).toList();
  }

  /// This plan with [task] added to the end of [section], with [details]
  /// indented under it, creating the heading where neither the section nor the
  /// file exists yet; the rest of the file stands, since the prose in it is not
  /// ours to rewrite.
  PlanDocument add(String task, {String? section, String details = ""}) {
    final named = section?.trim() ?? "";
    final heading = named.isEmpty ? planDefaultSection : named;
    final entry = [
      "- [ ] ${task.trim()}",
      for (final line in details.trim().split("\n"))
        if (details.trim().isNotEmpty)
          line.trim().isEmpty ? "" : "$_detailIndent${line.trimRight()}",
    ];
    if (text.trim().isEmpty) {
      return PlanDocument("# Plan\n\n## $heading\n\n${entry.join("\n")}\n");
    }
    final lines = text.split("\n");
    var at = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim() != "## $heading") continue;
      // The section runs to the next heading; the task goes after whatever it
      // holds, ahead of the blank lines that close it.
      at = i + 1;
      while (at < lines.length && !lines[at].startsWith("#")) {
        at++;
      }
      while (at > i + 1 && lines[at - 1].trim().isEmpty) {
        at--;
      }
      // A section with nothing in it yet keeps the blank line under its
      // heading.
      if (at == i + 1) {
        final rest = lines.sublist(at).skipWhile((l) => l.trim().isEmpty);
        return PlanDocument(
          [...lines.sublist(0, at), "", ...entry, "", ...rest].join("\n"),
        );
      }
      break;
    }
    // A section nobody wrote yet is opened at the end, so the task is not
    // filed under whatever heading came before it.
    if (at < 0) {
      return PlanDocument(
        "${text.trimRight()}\n\n## $heading\n\n${entry.join("\n")}\n",
      );
    }
    return PlanDocument(
      [...lines.sublist(0, at), ...entry, ...lines.sublist(at)].join("\n"),
    );
  }

  /// This plan with the task at [index] (1-based, as [tasks] numbers them) set
  /// to [status]; only that line's marker is rewritten, and null means no such
  /// task.
  PlanDocument? mark(int index, PlanTaskStatus status) {
    final lines = text.split("\n");
    var at = 0;
    for (var i = 0; i < lines.length; i++) {
      if (_taskLine(lines[i]) == null) continue;
      at++;
      if (at != index) continue;
      final marker = switch (status) {
        PlanTaskStatus.pending => "[ ]",
        PlanTaskStatus.inProgress => "[~]",
        PlanTaskStatus.done => "[x]",
      };
      lines[i] = lines[i].replaceFirstMapped(
        _taskHead,
        (m) => "${m[1]}$marker ",
      );
      return PlanDocument(lines.join("\n"));
    }
    return null;
  }
}

/// Whether a tool named [toolName] can change the plan; a `bash` that rewrites
/// it is not among them, as [planRevision] says.
bool writesPlan(String toolName) => _planWriters.contains(toolName);

/// The `plan_add` tool's result; no index is claimed, since where the task went
/// is a section's end, not necessarily the plan's, and the numbers the model
/// uses are the ones a taken task reports.
String planAddResult(String task, (int done, int total) progress) =>
    "Added: ${task.trim()}. ${progress.$2} task(s) in the plan, "
    "${progress.$1} done.";

/// A taken task's result — the task and the plan written for it, so the work
/// starts from what the user approved.
String planNextResult(PlanTask task, (int done, int total) progress) => [
  "Task ${task.index} of ${progress.$2}: ${task.text}",
  if (task.details.isNotEmpty) task.details,
].join("\n\n");

String planDoneResult(PlanTask task, (int done, int total) progress) =>
    "Task ${task.index} done: ${task.text}. ${progress.$1} of ${progress.$2} "
    "tasks done.";

/// The verdict `present_plan` asks with: one fixed question, the plan drawn in
/// the chat above it, Go as the one option and any other answer the change the
/// user wants.
class PlanApproval extends AskQuestion {
  PlanApproval(String? title, [Translations? tr])
    : this._(title, tr ?? englishWords);

  PlanApproval._(this.title, Translations tr)
    : super(
        question: title == null || title.isEmpty
            ? tr.transcript.approveThisPlan
            : tr.transcript.approveThePlanTitle(title: title),
        summary: tr.transcript.thePlanIsInThe,
        options: [AskOption(label: tr.transcript.go, value: "go")],
      );

  final String? title;

  /// The app's own words, unlike a question of the model's.
  @override
  PlanApproval shown(Translations tr) => PlanApproval(title, tr);
}

/// The question as another device reads it: the call's arguments name a title,
/// not questions, so the questions are what travels as
/// `AskRequest.argumentsJson`.
String planApprovalQuestionsJson(String? title) =>
    askQuestionsJson([PlanApproval(title)]);

/// What `present_plan` reports, riding in the tool result so the projection
/// words it the same way live or read back out of the log.
String planVerdict(String? verdict) => switch (verdict) {
  "go" =>
    "Approved: the user pressed Go. Work through the plan one task at a "
        "time, calling $planDoneToolName as each is finished, and do not "
        "stop until the last is done unless you need the user.",
  null =>
    "The user did not answer. End the turn with one line saying the plan "
        "is waiting for Go; their next message is the answer.",
  final changes =>
    "The user asked for changes: \"$changes\". Revise the plan "
        "(edit $planFileName, or add tasks with $planAddToolName) and "
        "present it again. Do not start executing until the answer is Go.",
};

/// A `present_plan` call's title; everything is optional, so only a body that
/// is not an object at all fails.
({String? title})? presentPlanArgsFrom(String? json) {
  if (decodeArgs(json) == null) return null;
  return (title: stringArg(json, "title"));
}
