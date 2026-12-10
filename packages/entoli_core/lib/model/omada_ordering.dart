import "l10n/translation.dart";

/// How the agents of a project's rounds run. The project's Omada section
/// names the default for its chats; a chat's own override, where Phase 2
/// adds one, wins over it.
enum OmadaOrdering {
  sequential,
  parallel,
  relay;

  /// Whether the room waits for every running turn to end before it hands
  /// off or dispatches what was said meanwhile. Relay alone does not.
  bool get waitsForWave => this != relay;

  /// Whether a dispatch pass may start a member's next item. [started] is how
  /// many items this pass has started; [memberBusy], whether the member has a
  /// turn in flight. The room-wide wait is [waitsForWave]'s, at the callers.
  bool admits({required int started, required bool memberBusy}) =>
      switch (this) {
        sequential => started == 0,
        parallel => true,
        relay => !memberBusy,
      };
}

/// Human-readable labels, shared by the project settings page so the
/// dropdown and the section's inherited entry name the same thing. The
/// parallel ordering is Crossfire: several members working at the same time,
/// each writing their own reply. Relay is the same start with no wave
/// barrier: what a reply names runs while its siblings are still speaking.
final omadaOrderingLabels = {
  OmadaOrdering.sequential: Phrase((tr) => tr.model.sequential),
  OmadaOrdering.parallel: Phrase((tr) => tr.model.crossfire),
  OmadaOrdering.relay: Phrase((tr) => tr.model.relay),
};

/// One line each, under the ordering dropdown: what the round does under
/// that ordering. The description shown is the effective one — the
/// project's pick, else the app default, else relay.
final omadaOrderingDescriptions = {
  OmadaOrdering.sequential: Phrase((tr) => tr.model.membersRunOneAfterAnother),
  OmadaOrdering.parallel: Phrase((tr) => tr.model.membersRunAtTheSame),
  OmadaOrdering.relay: Phrase((tr) => tr.model.membersStartAsSoonAs),
};

/// The default when nothing is set anywhere: relay.
const defaultOmadaOrdering = OmadaOrdering.relay;
