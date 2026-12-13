import "goal.dart";
import "prompt_library.dart";
import "shell.dart" show shellBypassCommand;

/// A skill whose frontmatter says `invocation: callback` runs code rather than
/// expanding its body as a prompt template — the same one `/` namespace the
/// opencode-era offered commands under, where the frontmatter decided what a
/// send meant. What it runs is one of these, by skill name: a name the enum
/// does not carry means the callback is not implemented, and the skill falls
/// back to being the ordinary template expansion it would have been without
/// the key.
///
/// A callback turn is not sent to a model as typed — the same pre-model route
/// the `!` shell bypass takes — so the places that must not route a message to
/// a model read [wiredSkillFromText] beside [shellBypassCommand]. The enum is
/// the closed set, which is why the match is by name alone: a build-stable
/// name is answered the same by every reader, and the reader of a turn being
/// resent cannot ask what the frontmatter said when it ran.
///
/// `goal` is the one whose callback can end in a model turn: setting a goal
/// and resuming one change the chat's goal and then start the work, the
/// projection wording the message as the kickoff — see [wiredRunsModel].
enum WiredSkill { compact, goal }

/// A callback message read: which one, and what followed its name.
typedef WiredCall = ({WiredSkill skill, String arguments});

/// The wired skills by name — the enum is the closed set, so this is the one
/// lookup the dispatch shares.
final _byName = {for (final s in WiredSkill.values) s.name: s};

/// The callback [text] would run, with the arguments after the name, or null
/// where it dispatches as an ordinary message. The same [skillReference] shape
/// the expansion reads — the whole message is `/name arguments` — so a text the
/// composer's menu could offer is one this answers, and anything else is prose.
///
/// Read beside [shellBypassCommand] by the dispatch and by every caller that
/// must not hand a callback message to a model: the title namer, the resume
/// offer, and the composer's dress-up.
WiredCall? wiredSkillFromText(String text) {
  final match = skillReference.firstMatch(text.trim());
  if (match == null) return null;
  return switch (_byName[match.group(1)!]) {
    null => null,
    final skill => (skill: skill, arguments: match.group(2) ?? ""),
  };
}

/// Whether the callback [text] runs hands a turn to a model after all: a goal
/// being set or resumed. Such a turn is resumable like any other, and its
/// message is worded for the model by the projection rather than kept from
/// it; every other callback appends nothing a model wrote.
bool wiredRunsModel(String text) => switch (wiredSkillFromText(text)) {
  (skill: WiredSkill.goal, :final arguments) => goalCommandOf(
    arguments,
  ).runsModel,
  _ => false,
};

/// Whether a model answers the turn [text] opens: anything but a `!` command
/// and a callback that hands nothing to a model (`/compact`, `/goal clear`).
/// What Continue carries on and replies are suggested under.
///
/// Matched by name alone rather than against the library: this runs on a
/// reload, where what the skill's frontmatter says today is not what it said
/// when the turn was sent, and a name in the enum is the closed set the
/// dispatch reads. The one cost is a user's own template skill shadowing a
/// wired name, whose turn then reads as a callback's.
bool answeredByModel(String text) =>
    shellBypassCommand(text) == null &&
    (wiredSkillFromText(text) == null || wiredRunsModel(text));

/// A `!` command or a callback `/skill` rather than something said: neither
/// addresses anyone, and neither steers a running turn.
bool isCommand(String text) =>
    shellBypassCommand(text) != null || wiredSkillFromText(text) != null;
