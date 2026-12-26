import "goal.dart";
import "plan.dart";
import "prompt_library.dart";
import "shell.dart" show shellBypassCommand;

/// A skill whose frontmatter says `invocation: callback` runs code rather than
/// expanding its body as a prompt template. A name the enum does not carry
/// means the callback is not implemented, and the skill falls back to ordinary
/// template expansion.
///
/// A callback turn is not sent to a model as typed, the same pre-model route
/// the `!` shell bypass takes, so the places that must not route a message to a
/// model read [wiredSkillFromText] beside [shellBypassCommand]. The match is by
/// name alone because the reader of a resent turn cannot ask what the
/// frontmatter said when it ran.
///
/// `goal` and `plan` are the ones whose callback can end in a model turn — see
/// [wiredRunsModel].
enum WiredSkill { compact, goal, plan }

typedef WiredCall = ({WiredSkill skill, String arguments});

final _byName = {for (final s in WiredSkill.values) s.name: s};

/// The callback [text] would run, with the arguments after the name, or null
/// where it dispatches as an ordinary message. Read beside [shellBypassCommand]
/// by the dispatch and every caller that must not hand a callback message to a
/// model.
WiredCall? wiredSkillFromText(String text) {
  final match = skillReference.firstMatch(text.trim());
  if (match == null) return null;
  return switch (_byName[match.group(1)!]) {
    null => null,
    final skill => (skill: skill, arguments: match.group(2) ?? ""),
  };
}

/// What the callback [text] hands a model in place of itself — a goal's
/// kickoff, or the words that say the work resumed — or null where no model
/// answers it. Worded off the text the log holds, so a reload and a resend
/// read the same; the skill's body is the user's note and never reaches a
/// model.
String? wiredModelText(String text) {
  final wired = wiredSkillFromText(text);
  return wired == null ? null : _modelText(wired);
}

String? _modelText(WiredCall wired) => switch (wired) {
  (skill: WiredSkill.goal, :final arguments) => GoalCommand.parse(
    arguments,
  ).modelText,
  (skill: WiredSkill.plan, :final arguments) => PlanCommand.parse(
    arguments,
  ).modelText,
  _ => null,
};

/// Whether the callback [text] runs hands a turn to a model after all: a goal
/// being set or resumed, or a plan resumed. Such a turn is resumable like any
/// other.
bool wiredRunsModel(String text) => wiredModelText(text) != null;

/// Whether a model answers the turn [text] opens: anything but a `!` command
/// and a callback that hands nothing to a model (`/compact`, `/goal clear`).
///
/// Matched by name alone rather than against the library, since this runs on a
/// reload where the frontmatter may have changed. The one cost is a user's own
/// template skill shadowing a wired name.
bool answeredByModel(String text) {
  if (shellBypassCommand(text) != null) return false;
  final wired = wiredSkillFromText(text);
  return wired == null || _modelText(wired) != null;
}

/// A `!` command or a callback `/skill` rather than something said: neither
/// addresses anyone or steers a running turn.
bool isCommand(String text) =>
    shellBypassCommand(text) != null || wiredSkillFromText(text) != null;
