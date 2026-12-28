import "package:flutter/widgets.dart";

import "markdown.dart";
import "signal.dart";

/// One page of the tutorial: a heading, what to read, and what to point at.
class TutorialStep {
  const TutorialStep({
    required this.id,
    required this.title,
    required this.content,
    this.anchors = const [],
    this.interactive = false,
    this.passesOn,
  });

  /// A step whose content is markdown, drawn the way a reply is.
  factory TutorialStep.markdown({
    required String id,
    required String title,
    required String markdown,
    List<String> anchors = const [],
    bool interactive = false,
    TutorialSignal? passesOn,
  }) => TutorialStep(
    id: id,
    title: title,
    anchors: anchors,
    interactive: interactive,
    passesOn: passesOn,
    content: (context) => TutorialMarkdown(markdown),
  );

  /// Identifies the step; not shown.
  final String id;

  /// The heading at the top of the guide window.
  final String title;

  /// What the window says, usually a [TutorialMarkdown].
  final WidgetBuilder content;

  /// The [TutorialAnchor]s the guide window sits beside, taken as one box: the
  /// window is placed off their whole box and an interactive step leaves its
  /// hole over it. Empty, or none of them on screen, centres the window.
  final List<String> anchors;

  /// Whether the user works the anchored widgets while this step is up: they
  /// stay lit, take taps and typing, and everything else on the page stays
  /// blocked. A step with no anchor on screen blocks the page whatever this
  /// says.
  final bool interactive;

  /// The signal that unlocks Next. Until [TutorialSignals.fire] reaches the
  /// guide with it while this step is up, Next is disabled; a step already
  /// passed stays passed when the tutorial is walked back to it.
  final TutorialSignal? passesOn;
}
