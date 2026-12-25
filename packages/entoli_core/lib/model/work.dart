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
}

/// Tracked work as it stands: the fold of its marks.
abstract interface class WorkState {
  /// Whether the agent carries on with the work at a stop.
  bool get isActive;
}

/// The words meaning clear, once for `/goal` and `/plan`.
const workClearWords = {"clear", "stop", "off", "reset", "none", "cancel"};

/// How a pause the user asked for is written in the record, once for both.
const workPausedReason = "Paused by you.";
