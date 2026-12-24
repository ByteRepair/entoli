import "package:flutter/material.dart";

import "markdown_text.dart";

/// A message's text in the form it is drawn in: finished markdown, raw text
/// still arriving, or a failure. One class per form, so an impossible mix (an
/// error with a caret) cannot be built.
sealed class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key});

  final String text;
}

/// Finished text, drawn as markdown.
final class MarkdownMessageText extends MessageText {
  const MarkdownMessageText(super.text, {super.key, this.onTapLink});

  final ValueChanged<String>? onTapLink;

  @override
  Widget build(BuildContext context) =>
      MarkdownText(text, onTapLink: onTapLink);
}

/// Text still arriving: raw, ending in a caret where [caret] says the turn is
/// writing it now.
final class LiveMessageText extends MessageText {
  const LiveMessageText(super.text, {super.key, this.caret = false});

  /// This is the text being written right now, so it ends in a caret.
  final bool caret;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    // Rich only where there is a caret to put in it. Folding both into one
    // `Text.rich` reads tidier and costs the plain string: `Text.data` is
    // null for a span, so a live part without a caret would stop being
    // something `find.text` and `.data` can reach, for no gain on screen.
    if (!caret) return Text(text, style: style);
    return caretText(text, style, color: theme.colorScheme.primary);
  }
}

/// A failure, in the error colour: never markdown.
final class ErrorMessageText extends MessageText {
  const ErrorMessageText(super.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.error,
      ),
    );
  }
}

/// [text] ending in a [StreamingCaret], for text still arriving.
Text caretText(String text, TextStyle? style, {required Color color}) =>
    Text.rich(
      TextSpan(
        text: text,
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: StreamingCaret(
              color: color,
              // A bare rectangle inside the span rather than text in it, so
              // nothing else gives it a height.
              height: style?.fontSize ?? 14,
            ),
          ),
        ],
      ),
      style: style,
    );

/// Sits at the end of the text while it is still arriving; the bubble's spinner
/// answers for a reply that has said nothing yet.
///
/// It fades rather than blinking: a hard blink beside prose that is itself
/// growing reads as two things moving.
class StreamingCaret extends StatefulWidget {
  const StreamingCaret({super.key, required this.color, required this.height});

  final Color color;
  final double height;

  @override
  State<StreamingCaret> createState() => _StreamingCaretState();
}

class _StreamingCaretState extends State<StreamingCaret>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  /// Built once beside the controller rather than in `build`: a streaming reply
  /// rebuilds on every coalesced delta, and a fresh `Animation` each time makes
  /// the render object drop and re-add its listener for no change.
  ///
  /// It fades to 0.2 rather than to nothing, which also keeps the opacity layer
  /// a repaint boundary throughout — at zero it stops being one twice a cycle
  /// and takes the paragraph above it into the repaint.
  late final _opacity = _pulse.drive(Tween(begin: 1.0, end: 0.2));

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _opacity,
    child: Container(
      margin: const EdgeInsets.only(left: 2),
      width: 2,
      height: widget.height,
      color: widget.color,
    ),
  );
}
