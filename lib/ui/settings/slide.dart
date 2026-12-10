import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart" show Edition;

/// A slide's head as a newspaper sets one: the headline, the standfirst
/// under it in the reading face, and a hairline closing both.
class SlideHead extends StatelessWidget {
  const SlideHead({
    super.key,
    required this.title,
    required this.standfirst,
    this.done = false,
  });

  final String title;
  final String standfirst;

  /// Whether the standfirst reports something reached: ticked, in green.
  final bool done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = done
        ? Edition.of(context).success
        : theme.colorScheme.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.headlineMedium),
            const SizedBox(height: 8),
            Row(
              children: [
                if (done) ...[
                  Icon(Icons.check_circle, size: 18, color: muted),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    standfirst,
                    style: theme.textTheme.bodyLarge?.copyWith(color: muted),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Head, then whatever the slide adds under it. The head stays put and
/// only what is under its hairline scrolls, so the hairline is the edge.
class Slide extends StatelessWidget {
  const Slide({
    super.key,
    required this.title,
    required this.standfirst,
    this.done = false,
    required this.children,
  });

  final String title;
  final String standfirst;
  final bool done;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SlideHead(title: title, standfirst: standfirst, done: done),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Rows parted by hairlines under the words, [indent] past the icon.
List<Widget> ruled(List<Widget> rows, {double indent = 40}) => [
  for (final (i, row) in rows.indexed) ...[
    if (i > 0) Divider(height: 1, indent: indent),
    row,
  ],
];
