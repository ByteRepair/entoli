/// What came of a draft the user was handed to finish: the system's compose
/// sheet answers how it was closed, a hand-off to another app only that it
/// opened.
enum DraftOutcome {
  /// Handed to the mail or messages app, which says nothing back.
  opened,
  saved,
  sent,
  cancelled,

  /// Put in the account's Drafts folder, where the user's mail app finds
  /// it.
  filed;

  String get wire => switch (this) {
    opened => "The draft is open for the user to finish and send.",
    saved => "The user saved the draft without sending it.",
    sent => "The user sent it.",
    cancelled => "The user closed the draft without sending it.",
    filed =>
      "The draft is in the Drafts folder for the user to finish and send.",
  };
}
