import "package:flutter/widgets.dart";

import "markdown.dart";
import "signal.dart";

/// What the page under the guide may do while a step is up.
enum TutorialStepMode {
  /// Dimmed and blocked; the anchors only place the guide window beside them.
  blocked,

  /// The anchors are left undimmed, so the user sees what the step is about,
  /// but taps and typing stay blocked.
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
    this.passesOn,
    this.awaits,
    this.onShown,
  });

  /// A step whose content is markdown, drawn the way a reply is.
  factory TutorialStep.markdown({
    required String id,
    required String title,
    required String markdown,
    List<String> anchors = const [],
    TutorialStepMode mode = TutorialStepMode.blocked,
    TutorialSignal? passesOn,
    String? awaits,
    VoidCallback? onShown,
  }) => TutorialStep(
    id: id,
    title: title,
    anchors: anchors,
    mode: mode,
    passesOn: passesOn,
    awaits: awaits,
    onShown: onShown,
    content: (context) => TutorialMarkdown(markdown),
  );

  /// Identifies the step; not shown.
  final String id;

  /// The heading at the top of the guide window.
  final String title;

  /// What the window says, usually a [TutorialMarkdown].
  final WidgetBuilder content;

  /// The [TutorialAnchor]s the guide window sits beside, taken as one box: the
  /// window is placed off their whole box and the step leaves a hole over
  /// each. Empty, or none of them on screen, centres the window.
  final List<String> anchors;

  /// What the page may do while this step is up. A step with no anchor on
  /// screen blocks the page whatever this says.
  final TutorialStepMode mode;

  /// The signal that unlocks Next. Until [TutorialSignals.fire] reaches the
  /// guide with it while this step is up, Next is disabled; a step already
  /// passed stays passed when the tutorial is walked back to it.
  final TutorialSignal? passesOn;

  /// The anchor that unlocks Next by appearing: for a step the user's action
  /// brings up the thing the next step points at. Next stays disabled until a
  /// [TutorialAnchor] of that id is on screen.
  final String? awaits;

  /// Called when the step comes up, to put the page in the state the step
  /// describes.
  final VoidCallback? onShown;
}
