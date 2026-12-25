/// A chat's goal: what `/goal <objective>` sets, and what keeps the agent
/// working across stops until a reviewer finds it met. See "Goals" in
/// `packages/entoli_core/lib/model/goals.md`.
library;

import "l10n/translation.dart";
import "models.dart";
import "system_notification.dart";
import "work.dart";

/// Where a goal stands; only [active] is reviewed when the agent stops.
enum GoalStatus {
  active,

  /// Paused by the user, or by a model that kept stopping without doing
  /// anything; `/goal resume` carries on.
  paused,

  met,

  /// The reviewer found it needs the user.
  blocked;

  /// What the strip and a row call this state: "Goal paused".
  Phrase get label => switch (this) {
    GoalStatus.active => Phrase((tr) => tr.transcript.goalActive),
    GoalStatus.paused => Phrase((tr) => tr.transcript.goalPaused),
    GoalStatus.met => Phrase((tr) => tr.transcript.goalMet),
    GoalStatus.blocked => Phrase((tr) => tr.transcript.goalBlocked),
  };
}

/// What a `goal` record moved the goal to, and what its row calls it; an
/// extension because the change enum lives in `models.dart`, under these.
extension GoalChangeLifecycle on GoalChange {
  /// Where the goal stands after this change, or null where it ended the goal
  /// or moved nothing.
  GoalStatus? get statusAfter => switch (this) {
    GoalChange.set || GoalChange.resumed => GoalStatus.active,
    GoalChange.paused => GoalStatus.paused,
    GoalChange.met => GoalStatus.met,
    GoalChange.blocked => GoalStatus.blocked,
    GoalChange.cleared => null,
    // Nothing moved, so there is no status to leave it in; [ChatGoal.of] reads
    // this as no change.
    GoalChange.answered => null,
  };

  Phrase get label => switch (this) {
    GoalChange.set => Phrase((tr) => tr.transcript.goalSet),
    GoalChange.resumed => Phrase((tr) => tr.transcript.goalResumed),
    GoalChange.paused => GoalStatus.paused.label,
    GoalChange.cleared => Phrase((tr) => tr.transcript.goalCleared),
    GoalChange.met => GoalStatus.met.label,
    GoalChange.blocked => GoalStatus.blocked.label,
    GoalChange.answered => Phrase((tr) => tr.transcript.goalAnswered),
  };
}

/// A chat's goal as it stands, the fold of the `goal` records on the thread
/// ([ChatGoal.of]), so a restart rebuilds it.
class ChatGoal implements WorkState {
  const ChatGoal({
    required this.objective,
    this.status = GoalStatus.active,
    this.reason,
  });

  /// The goal [marks] leave: a set starts one, a clear ends it, a stale mark
  /// about another goal moves nothing.
  static ChatGoal? of(Iterable<GoalMark> marks) {
    ChatGoal? goal;
    for (final mark in marks) {
      if (!mark.change.changesWork) continue;
      final starts = mark.change == GoalChange.set;
      if (!starts && goal?.objective != mark.objective) continue;
      goal = switch (mark.change.statusAfter) {
        null => null,
        final status => ChatGoal(
          objective: mark.objective,
          status: status,
          reason: status == GoalStatus.active ? null : mark.reason,
        ),
      };
    }
    return goal;
  }

  final String objective;

  final GoalStatus status;

  /// The reviewer's last word on it, or why it was paused.
  final String? reason;

  @override
  bool get isActive => status == GoalStatus.active;

  /// Where the goal stands, in one line: "Goal active: ship it"; the one
  /// wording so the strip's tooltip and a row that reports one cannot drift.
  String headline(Translations tr) => tr.model.statusObjective(
    objective: objective,
    status: status.label.said(tr),
  );

  /// What a `/goal` that changed nothing found, as the row it leaves — a clear
  /// with nothing to clear or a pause of a paused goal reports the state it
  /// found. See [GoalChange.answered].
  static String answerOf(ChatGoal? goal) =>
      goal == null ? "No goal was set" : goal.headline(englishWords);

  @override
  bool operator ==(Object other) =>
      other is ChatGoal &&
      other.objective == objective &&
      other.status == status &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(objective, status, reason);
}

extension ChatGoals on Chat {
  ChatGoal? get goal => ChatGoal.of(goals);
}

/// How many reviews in a row, in one turn, may follow a stretch with no tool
/// call before the goal pauses.
const maxGoalStalls = 3;

/// The chat's goal as a turn reaches it, read at every stop so a pause or a
/// clear mid-turn lands before the next review.
typedef GoalReader = ChatGoal? Function();

sealed class GoalCommand implements WorkCommand<ChatGoal, GoalChange, String> {
  const GoalCommand();

  /// The command [arguments] names; one word that is a verb is the verb,
  /// anything else is an objective.
  static GoalCommand parse(String arguments) {
    final words = arguments.trim();
    return switch (words.toLowerCase()) {
      "" => const GoalShow(),
      "pause" => const GoalPause(),
      "resume" => const GoalResume(),
      final w when workClearWords.contains(w) => const GoalClear(),
      _ => GoalSet(words),
    };
  }

  /// The message that sends this command — the inverse of [parse].
  @override
  String get text;

  /// Whether it hands a turn to a model; setting a goal and resuming one do.
  bool get runsModel => false;
}

class GoalSet extends GoalCommand {
  const GoalSet(this.objective);
  final String objective;

  @override
  String get text => "/goal $objective";

  @override
  bool get runsModel => true;

  @override
  WorkStep<GoalChange, String> onWork(ChatGoal? goal) => WorkStarts(
    GoalChange.set,
    (detail: objective, reason: null),
    tooEarly: englishWords.transcript.waitBeforeSettingGoal,
  );
}

class GoalShow extends GoalCommand {
  const GoalShow();

  @override
  String get text => "/goal";

  @override
  WorkStep<GoalChange, String> onWork(ChatGoal? goal) => const WorkAnswers();
}

class GoalPause extends GoalCommand {
  const GoalPause();

  @override
  String get text => "/goal pause";

  @override
  WorkStep<GoalChange, String> onWork(ChatGoal? goal) =>
      goal != null && goal.isActive
      ? WorkMoves(GoalChange.paused, (
          detail: goal.objective,
          reason: workPausedReason,
        ))
      : const WorkAnswers();
}

class GoalResume extends GoalCommand {
  const GoalResume();

  @override
  String get text => "/goal resume";

  @override
  bool get runsModel => true;

  @override
  WorkStep<GoalChange, String> onWork(ChatGoal? goal) => goal == null
      ? const WorkAnswers()
      : WorkStarts(GoalChange.resumed, (
          detail: goal.objective,
          reason: null,
        ), tooEarly: englishWords.transcript.waitBeforeResumingGoal);
}

/// `/goal clear`, and the words Claude Code takes for it.
class GoalClear extends GoalCommand {
  const GoalClear();

  @override
  String get text => "/goal clear";

  @override
  WorkStep<GoalChange, String> onWork(ChatGoal? goal) => goal == null
      ? const WorkAnswers()
      : WorkMoves(GoalChange.cleared, (detail: goal.objective, reason: null));
}

/// What the model reads in place of `/goal <objective>`; worded from the log by
/// the projection, so a reload and a resend read the same.
String goalKickoff(String objective) => [
  "The user set a goal for this conversation:",
  "",
  "<goal>",
  objective,
  "</goal>",
  "",
  "Work toward it until it is fully achieved, then finish with a reply "
      "that shows the evidence: what you ran or checked, and what it showed. "
      "Each time you end a reply without a tool call, a reviewer reads the "
      "conversation and decides whether the goal is met. A claim without "
      "evidence does not count, and if it is not met you will be asked to "
      "carry on. If you are blocked — you need the user's decision, access "
      "or information — say so plainly and stop.",
].join("\n");

/// What the model reads in place of `/goal resume`.
const goalResumedText =
    "The user resumed the goal set earlier in this conversation. Carry on "
    "working toward it until it is fully achieved, and finish with a reply "
    "that shows the evidence.";

/// The reviewer's verdict, sent back as a nudge: the goal, the reason, and the
/// next step where the reviewer named one.
String goalNudge(String objective, String reason, String? next) =>
    systemNotification([
      "The goal is not met yet, so the turn carries on.",
      "<goal>",
      objective,
      "</goal>",
      "Reviewer: $reason",
      if (next != null && next.trim().isNotEmpty) "Next step: ${next.trim()}",
      "Take the next concrete step now, verify the result, and show the "
          "evidence. If you are blocked, say so plainly and stop.",
    ]);
