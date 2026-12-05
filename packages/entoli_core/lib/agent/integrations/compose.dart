/// What came of a draft the user was handed to finish: the system's compose
/// sheet answers how it was closed, a hand-off to another app only that it
/// opened.
enum DraftOutcome {
  /// Handed to the mail or messages app, which says nothing back.
  opened,
  saved,
  sent,
  cancelled;

  String get wire => switch (this) {
    opened => "The draft is open for the user to finish and send.",
    saved => "The user saved the draft without sending it.",
    sent => "The user sent it.",
    cancelled => "The user closed the draft without sending it.",
  };
}
