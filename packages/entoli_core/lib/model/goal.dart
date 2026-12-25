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
  blocked,
}

/// A chat's goal as it stands, the fold of the `goal` records on the thread
/// ([goalOf]), so a restart rebuilds it.
class ChatGoal implements WorkState {
  const ChatGoal({
    required this.objective,
    this.status = GoalStatus.active,
    this.reason,
  });

  final String objective;

  final GoalStatus status;

  /// The reviewer's last word on it, or why it was paused.
  final String? reason;

  @override
  bool get isActive => status == GoalStatus.active;

  @override
  bool operator ==(Object other) =>
      other is ChatGoal &&
      other.objective == objective &&
      other.status == status &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(objective, status, reason);
}

GoalStatus? goalStatusAfter(GoalChange change) => switch (change) {
  GoalChange.set || GoalChange.resumed => GoalStatus.active,
  GoalChange.paused => GoalStatus.paused,
  GoalChange.met => GoalStatus.met,
  GoalChange.blocked => GoalStatus.blocked,
  GoalChange.cleared => null,
  // Nothing moved, so there is no status to leave it in; [goalOf] reads this as
  // no change.
  GoalChange.answered => null,
};

/// The goal [marks] leave: a set starts one, a clear ends it, a stale mark
/// about another goal moves nothing.
ChatGoal? goalOf(Iterable<GoalMark> marks) {
  ChatGoal? goal;
  for (final mark in marks) {
    if (!mark.change.changesWork) continue;
    final starts = mark.change == GoalChange.set;
    if (!starts && goal?.objective != mark.objective) continue;
    goal = switch (goalStatusAfter(mark.change)) {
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

extension ChatGoals on Chat {
  ChatGoal? get goal => goalOf(goals);
}

/// How many reviews in a row, in one turn, may follow a stretch with no tool
/// call before the goal pauses.
const maxGoalStalls = 3;

/// The chat's goal as a turn reaches it, read at every stop so a pause or a
/// clear mid-turn lands before the next review.
typedef GoalReader = ChatGoal? Function();

sealed class GoalCommand {
  const GoalCommand();

  /// The message that sends this command — the inverse of [goalCommandOf].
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
}

class GoalShow extends GoalCommand {
  const GoalShow();

  @override
  String get text => "/goal";
}

class GoalPause extends GoalCommand {
  const GoalPause();

  @override
  String get text => "/goal pause";
}

class GoalResume extends GoalCommand {
  const GoalResume();

  @override
  String get text => "/goal resume";

  @override
  bool get runsModel => true;
}

/// `/goal clear`, and the words Claude Code takes for it.
class GoalClear extends GoalCommand {
  const GoalClear();

  @override
  String get text => "/goal clear";
}

const _clearWords = {"clear", "stop", "off", "reset", "none", "cancel"};

/// The command [arguments] names; one word that is a verb is the verb, anything
/// else is an objective.
GoalCommand goalCommandOf(String arguments) {
  final words = arguments.trim();
  return switch (words.toLowerCase()) {
    "" => const GoalShow(),
    "pause" => const GoalPause(),
    "resume" => const GoalResume(),
    final w when _clearWords.contains(w) => const GoalClear(),
    _ => GoalSet(words),
  };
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

/// Where a goal stands, in one line: "Goal active: ship it"; the one wording so
/// the strip's tooltip and a row that reports one cannot drift.
String goalHeadline(Translations tr, ChatGoal goal) => tr.model.statusObjective(
  objective: goal.objective,
  status: goalStatusLabel(goal.status).said(tr),
);

/// What a `/goal` that changed nothing found, as the row it leaves — a clear
/// with nothing to clear or a pause of a paused goal reports the state it
/// found. See [GoalChange.answered].
String goalAnswer(ChatGoal? goal) =>
    goal == null ? "No goal was set" : goalHeadline(englishWords, goal);

Phrase goalStatusLabel(GoalStatus status) => switch (status) {
  GoalStatus.active => Phrase((tr) => tr.transcript.goalActive),
  GoalStatus.paused => Phrase((tr) => tr.transcript.goalPaused),
  GoalStatus.met => Phrase((tr) => tr.transcript.goalMet),
  GoalStatus.blocked => Phrase((tr) => tr.transcript.goalBlocked),
};

Phrase goalChangeLabel(GoalChange change) => switch (change) {
  GoalChange.set => Phrase((tr) => tr.transcript.goalSet),
  GoalChange.resumed => Phrase((tr) => tr.transcript.goalResumed),
  GoalChange.paused => Phrase((tr) => tr.transcript.goalPaused),
  GoalChange.cleared => Phrase((tr) => tr.transcript.goalCleared),
  GoalChange.met => Phrase((tr) => tr.transcript.goalMet),
  GoalChange.blocked => Phrase((tr) => tr.transcript.goalBlocked),
  GoalChange.answered => Phrase((tr) => tr.transcript.goalAnswered),
};
