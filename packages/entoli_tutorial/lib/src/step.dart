import "package:flutter/widgets.dart";

import "markdown.dart";
import "signal.dart";

/// What the page under the guide may do while a step is up.
enum TutorialStepMode {
  /// Dimmed and blocked; the anchors only place the guide window beside them.
  blocked,

  /// The anchors are left undimmed, so the user sees what the step is about,
  /// but taps and typing stay blocked — except for the anchors named in
  /// [TutorialStep.live], which stay lit and live.
  highlighted,

  /// The anchors are undimmed and live: taps and typing reach them, and
  /// nothing else on the page does.
  interactive,
}

/// One page of the tutorial: a heading, what to read, and what to point at.
class TutorialStep {
  const TutorialStep({
    required this.id,
    required this.title,
    required this.content,
    this.anchors = const [],
    this.mode = TutorialStepMode.blocked,
    this.live = const [],
    this.passesOn,
    this.awaits,
    this.advance = false,
    this.onShown,
    this.chapter,
  });

  /// A step whose content is markdown, drawn the way a reply is.
  factory TutorialStep.markdown({
    required String id,
    required String title,
    required String markdown,
    List<String> anchors = const [],
    TutorialStepMode mode = TutorialStepMode.blocked,
    List<String> live = const [],
    TutorialSignal? passesOn,
    String? awaits,
    bool advance = false,
    void Function(BuildContext context)? onShown,
    String? chapter,
  }) => TutorialStep(
    id: id,
    title: title,
    anchors: anchors,
    mode: mode,
    live: live,
    passesOn: passesOn,
    awaits: awaits,
    advance: advance,
    onShown: onShown,
    chapter: chapter,
    content: (context) => TutorialMarkdown(markdown),
  );

  /// Identifies the step; not shown.
  final String id;

  /// The heading at the top of the guide window.
  final String title;

  /// What the window says, usually a [TutorialMarkdown].
  final WidgetBuilder content;

  /// The [Anchor]s the guide window sits beside, taken as one box: the
  /// window is placed off their whole box and the step leaves a hole over
  /// each. Empty, or none of them on screen, centres the window.
  final List<String> anchors;

  /// What the page may do while this step is up. A step with no anchor on
  /// screen blocks the page whatever this says.
  final TutorialStepMode mode;

  /// The ids among [anchors] a [TutorialStepMode.highlighted] step still lets
  /// the user use: the anchors are all lit, but only these take taps and
  /// typing. Ignored by the other modes, where [mode] already says which of
  /// the anchors are live.
  final List<String> live;

  /// The signal that unlocks Next. Until [TutorialSignals.fire] reaches the
  /// guide with it while this step is up, Next is disabled; a step already
  /// passed stays passed when the tutorial is walked back to it.
  final TutorialSignal? passesOn;

  /// The anchor that unlocks Next by appearing: for a step the user's action
  /// brings up the thing the next step points at. Next stays disabled until a
  /// [Anchor] of that id is on screen.
  final String? awaits;

  /// Whether the step moves on by itself the moment [passesOn] fires or
  /// [awaits] is on screen, rather than waiting for Next: what the user just
  /// did brings up the thing the next step points at, so the guide turns to
  /// it. Arriving at such a step — walking back to it — does not turn it on
  /// its own; only the gate opening does.
  final bool advance;

  /// Called with the guide's own context when the step comes up, to put the
  /// page in the state the step describes. That context sits in the root
  /// overlay, so it reaches the navigator and the provider scope.
  final void Function(BuildContext context)? onShown;

  /// Consecutive steps with the same chapter count as one step in the progress
  /// the guide shows, so a step can be one interaction while the tutorial reads
  /// as a few steps. Null makes the step a chapter of its own.
  final String? chapter;
}
