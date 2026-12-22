import "l10n/translation.dart";

/// How the agents of a project's rounds run; a chat's own override, where
/// there is one, wins over the project's.
enum OmadaOrdering {
  sequential,
  parallel,
  relay;

  /// Whether the room waits for every running turn to end before it hands off
  /// or dispatches; relay alone does not.
  bool get waitsForWave => this != relay;

  /// Whether a dispatch pass may start a member's next item; [started] is how
  /// many items this pass has started, and [memberBusy] whether the member has
  /// a turn in flight. The room-wide wait is [waitsForWave]'s, at the callers.
  bool admits({required int started, required bool memberBusy}) =>
      switch (this) {
        sequential => started == 0,
        parallel => true,
        relay => !memberBusy,
      };
}

/// Human-readable labels, shared with the project settings page so the
/// dropdown and its inherited entry name the same thing; parallel is labelled
/// Crossfire.
final omadaOrderingLabels = {
  OmadaOrdering.sequential: Phrase((tr) => tr.model.sequential),
  OmadaOrdering.parallel: Phrase((tr) => tr.model.crossfire),
  OmadaOrdering.relay: Phrase((tr) => tr.model.relay),
};

/// One line under the ordering dropdown for each ordering; the description
/// shown is the effective one: the project's pick, else the app default, else
/// relay.
final omadaOrderingDescriptions = {
  OmadaOrdering.sequential: Phrase((tr) => tr.model.membersRunOneAfterAnother),
  OmadaOrdering.parallel: Phrase((tr) => tr.model.membersRunAtTheSame),
  OmadaOrdering.relay: Phrase((tr) => tr.model.membersStartAsSoonAs),
};

const defaultOmadaOrdering = OmadaOrdering.relay;
