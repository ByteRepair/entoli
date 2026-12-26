import "../model/models.dart";
import "../model/reaction.dart";

/// What a page needs of whatever is driving its turn. `ChatController` for a
/// chat on this device, `MirrorChatController` for one whose home device is a
/// paired peer — the widgets between them are the same either way, and only
/// where the work happens differs.
abstract interface class TurnDriver {
  /// While a turn runs, [text] steers it unless [queue] holds it for after.
  Future<void> send(String text, {List<Attachment> attachments, bool queue});

  /// A say still waiting for its turn to read it, sent after the turn instead.
  Future<void> queueSteer(String id);

  /// A say queued after the running turn, said into it now instead. False
  /// where it no longer waits, or no running turn would read it.
  Future<bool> steerQueued(String id);

  /// A say steering the running turn read now rather than at the next step:
  /// what the turn is blocked on ends, and the say goes in. False where no
  /// running turn still holds it.
  bool steerNow(String id);

  /// Take back a say, steering or queued, that no turn has yet: what it was
  /// sent with, or null where a turn already has it.
  Future<Draft?> withdrawSay(String id);

  /// Remove a say, steering or queued, that no turn has yet.
  Future<void> removeSay(String id);

  /// Whether [text], sent now, would steer the running turn rather than be
  /// queued after it.
  bool steers(String text);

  /// Whether the says waiting above the composer can be moved, taken back or
  /// removed here: a mirror's are the home device's, and it can only ask for
  /// a steered one to be read now.
  bool get waitingEditable => true;

  Future<void> resume();
  Future<void> abort();
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  });
  Future<void> answerQuestions(String requestId, List<String?> answers);
  Future<void> editAndResend(String messageId, String text);
  Future<void> regenerate(String messageId);

  /// React to any message, the user's own included — said to whoever wrote
  /// it — or take back a reaction it already has.
  Future<void> react(String messageId, Reaction reaction);

  /// Moves the dynamic card on call [callId]'s result to [state], or back to
  /// the data it was shown with where [state] is null.
  Future<void> setCardState(String callId, Map<String, dynamic>? state);

  Future<void> stepThread(String messageId, int step);
  Future<void> deleteThread(String messageId);

  /// Whether an approval answer may write a standing rule here. False for a
  /// mirrored chat: the banner is being answered from the other device, and
  /// the rule is the home device's to write — its banner asks the question,
  /// so offering it twice would be two answers to one call.
  bool get rulesWritable => true;
}
