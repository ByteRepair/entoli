import "package:entoli_core/model/formatting.dart" show safeCut, safeTail;

/// What the model holding a live conversation is told the agent did, in words
/// its instructions say how to take. What the agent wrote is bounded, keeping
/// both ends.
final class AgentReport {
  const AgentReport._(String said) : text = "[Agent] $said";

  /// What the agent wrote on its way.
  AgentReport.progress(String text) : this._("So far: ${_bounded(text)}");

  /// The turn waits for [what] to be allowed.
  AgentReport.approval(String what)
    : this._(
        "Waiting for the user to allow a step, on their screen: "
        "${_bounded(what)}",
      );

  /// The turn waits for the user to answer [questions].
  AgentReport.questions(Iterable<String> questions)
    : this._(
        "Waiting for the user to answer, on their screen: "
        "${_bounded(questions.join("\n"))}",
      );

  /// What the turn ended on.
  AgentReport.answer(String text)
    : this._(
        text.length > limit
            ? "Done. The answer is too long to say and is on the user's "
                  "screen: tell them so, and what it comes to. Its start and "
                  "its end:\n\n${_bounded(text)}"
            : "Done. This is on the user's screen too:\n\n$text",
      );

  AgentReport.failed(String error)
    : this._("The work failed: ${_bounded(error)}");

  static const nothing = AgentReport._("Stopped without an answer.");

  static const joined = AgentReport._(
    "Passed on to the work already under way, whose result is still to come.",
  );

  static const superseded = AgentReport._(
    "The user has typed something else into the chat since. What comes of it "
    "is on their screen: do not say the answer to what they asked before.",
  );

  /// Roughly a thousand tokens.
  static const limit = 4000;

  static String _bounded(String text) => text.length > limit
      ? "${safeCut(text, limit ~/ 2)}\n[…]\n${safeTail(text, limit ~/ 2)}"
      : text;

  final String text;
}
