import "package:flutter/material.dart";

/// A muted paragraph in the variant grey, as [SectionHeader]'s description is.
Widget mutedParagraph(
  BuildContext context,
  String text, {
  TextAlign? textAlign,
}) => Text(
  text,
  textAlign: textAlign,
  style: Theme.of(context).textTheme.bodySmall?.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  ),
);

/// The title over a group of settings with its description under it; [padding]
/// is for a page that already insets itself, as the agent editor's list does.
class SectionHeader extends StatelessWidget {
  const SectionHeader(
    this.title, {
    super.key,
    this.description,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 4),
  });

  final String title;
  final String? description;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        if (description != null) ...[
          const SizedBox(height: 4),
          mutedParagraph(context, description!),
        ],
      ],
    ),
  );
}

/// A note under a control, muted as a header's description is.
class Footnote extends StatelessWidget {
  const Footnote(
    this.text, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 8),
  });

  final String text;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: padding, child: mutedParagraph(context, text));
}
