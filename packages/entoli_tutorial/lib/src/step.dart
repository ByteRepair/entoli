import "package:flutter/widgets.dart";

import "markdown.dart";

/// One page of the tutorial: a heading, what to read, and what to point at.
class TutorialStep {
  const TutorialStep({
    required this.id,
    required this.title,
    required this.content,
    this.anchor,
  });

  /// A step whose content is markdown, drawn the way a reply is.
  factory TutorialStep.markdown({
    required String id,
    required String title,
    required String markdown,
    String? anchor,
  }) => TutorialStep(
    id: id,
    title: title,
    anchor: anchor,
    content: (context) => TutorialMarkdown(markdown),
  );

  /// Identifies the step; not shown.
  final String id;

  /// The heading at the top of the guide window.
  final String title;

  /// What the window says, usually a [TutorialMarkdown].
  final WidgetBuilder content;

  /// The [TutorialAnchor] the guide window sits beside. A step with no anchor,
  /// or one whose anchor is not on screen, centres the window.
  final String? anchor;
}
