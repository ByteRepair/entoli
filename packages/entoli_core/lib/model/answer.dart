import "chat_log.dart" show TurnEnd;
import "models.dart";
import "shell.dart" show ShellResult;

/// What a say was answered with: the [reply] that answers it, null where
/// nothing was begun, and how the turn writing it [end]ed, null where the
/// turn was cut off and left to carry on.
class Answer {
  const Answer(this.reply, this.end);

  /// Nothing answered: the room went, or was stopped first.
  const Answer.none() : reply = null, end = TurnEnd.aborted;

  final Message? reply;
  final TurnEnd? end;

  /// What the reply said, whole: one interrupted and carried on answers with
  /// both halves.
  String get said => reply?.plainText.trim() ?? "";

  /// This answer as the result of a call that asked [who] for it. Only a
  /// turn that finished succeeds; one that did not says why, beside what it
  /// had said by then.
  ShellResult resultFor(String who) {
    final reply = this.reply;
    if (reply == null) {
      return ShellResult.failed("$who stopped before it answered.");
    }
    final error = reply.parts.whereType<ErrorPart>().lastOrNull;
    final why = switch (end) {
      _ when error != null => "$who: ${error.message}",
      TurnEnd.done when said.isEmpty => "$who produced no output.",
      TurnEnd.done => null,
      TurnEnd.error => "$who stopped on an error.",
      TurnEnd.stepLimit => "$who ran out of steps before it finished.",
      TurnEnd.aborted => "$who was stopped before it finished.",
      null => "$who was interrupted before it finished.",
    };
    return why == null
        ? ShellResult(returnCode: 0, output: said)
        : ShellResult.failed(why, output: said);
  }
}
