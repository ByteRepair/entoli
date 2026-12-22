import "chat_log.dart" show TurnEnd;

/// How a turn sent by a [TurnSender] ended, in the words its callers say it
/// in.
enum TurnOutcome {
  done,
  error,

  /// It ran out of steps: nothing broke, and Continue carries it on.
  stepLimit,
  aborted;

  /// How a turn that ended for [reason] went; null is a turn that never ran.
  static TurnOutcome of(TurnEnd? reason) => switch (reason) {
    TurnEnd.done => done,
    TurnEnd.error => error,
    TurnEnd.stepLimit => stepLimit,
    TurnEnd.aborted || null => aborted,
  };
}

/// Says a prompt in a chat, by id, and waits for the turn it starts to end,
/// for a caller with no chat page of its own; the turn goes through the same
/// `ChatController` the UI uses. Not `TurnDriver`, which is the controller's
/// own face to its page.
abstract interface class TurnSender {
  /// [snippet] is the reply's text, for a caller that says what came of it.
  Future<({TurnOutcome outcome, String snippet})> send(
    String chatId,
    String prompt,
  );
}

/// Where a chat's turn stands, for a caller outside its page.
enum TurnStatus { idle, running, waitingForApproval, waitingForAnswer }

/// A chat's turn seen and stopped from outside its page, [TurnSender]'s other
/// half, implemented over the same controllers and never by building one; a
/// chat nobody has open has no controller.
abstract interface class TurnControl {
  TurnStatus statusOf(String chatId);

  /// Stops the turn running in [chatId], as the stop button does; false where
  /// none was running.
  Future<bool> stop(String chatId);
}
