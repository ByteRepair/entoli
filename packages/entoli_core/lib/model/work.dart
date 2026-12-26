/// The terms a chat's tracked work shares — a goal or a plan: a change to it
/// and the state it stands in. See "Tracked work" in
/// `packages/entoli_core/lib/model/goals.md`.
library;

/// One change to a chat's tracked work. A change that only reports what it
/// found ([changesWork] false, `answered`) leaves the state as it stood and is
/// kept so the verb that found nothing still leaves a row.
abstract interface class WorkChange {
  /// Whether this moved the work; the fold skips the ones that did not.
  bool get changesWork;

  /// Whether this starts the work afresh: what a fold reads as a new work, and
  /// the mark the other kind gives way to, since a chat holds one at a time.
  bool get startsWork;
}

/// Tracked work as it stands: the fold of its marks.
abstract interface class WorkState {
  /// Whether the agent carries on with the work at a stop.
  bool get isActive;
}

/// What a mark about the work carries: the content the row names — a goal's
/// objective, a plan's title — and why it stands where it does.
typedef WorkEntry<D> = ({D detail, String? reason});

/// A `/goal` or `/plan` command as the room reads it: what it says, and what
/// it does to the work as it stands.
abstract interface class WorkCommand<
  S extends WorkState,
  C extends WorkChange,
  D
> {
  /// The message that sends this command — the inverse of the parser.
  String get text;

  /// What a model reads in place of this command — a goal's kickoff, or the
  /// words that say the work resumed — or null where no model answers it.
  String? get modelText;

  /// What this command does to [work] as it stands.
  WorkStep<C, D> onWork(S? work);
}

/// What a command asks the room to do, in the terms every kind of tracked
/// work shares.
sealed class WorkStep<C extends WorkChange, D> {
  const WorkStep();
}

/// The command changed nothing: the room says what it found and writes the
/// kind's answered row.
final class WorkAnswers<C extends WorkChange, D> extends WorkStep<C, D> {
  const WorkAnswers();
}

/// The command moved the work now: [change] with [entry], after the last
/// message.
final class WorkMoves<C extends WorkChange, D> extends WorkStep<C, D> {
  const WorkMoves(this.change, this.entry);

  final C change;
  final WorkEntry<D> entry;
}

/// The command starts a turn: [change] with [entry] is written once the prompt
/// is on the log; [tooEarly] is the status line where a turn is already
/// running.
final class WorkStarts<C extends WorkChange, D> extends WorkStep<C, D> {
  const WorkStarts(this.change, this.entry, {required this.tooEarly});

  final C change;
  final WorkEntry<D> entry;
  final String tooEarly;
}

/// The word meaning clear, once for `/goal` and `/plan`: the command the
/// takeover's clear reads its record from.
const workClearWord = "clear";

/// Every word meaning clear.
const workClearWords = {
  workClearWord,
  "stop",
  "off",
  "reset",
  "none",
  "cancel",
};

/// How a pause the user asked for is written in the record, once for both.
const workPausedReason = "Paused by you.";

/// Why the plan was cleared: the goal that took the chat over from it.
const workReplacedByGoal = "Replaced by a goal.";

/// Why the goal was cleared: the plan that took the chat over from it.
const workReplacedByPlan = "Replaced by a plan.";
