import "package:flutter/material.dart";

/// A muted paragraph: body small in the variant grey. What [SectionHeader]'s
/// description is, without the header — the explanation a page carries under
/// a title that would only repeat its own name.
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

/// The title over a group of settings, with a line under it saying what the
/// group is for. Shared out of `settings_page.dart` when the Voice category
/// grew a file of its own: a category drawn somewhere else has to look like the
/// ones beside it, and two copies of this would be two answers to the spacing.
/// [padding] is for a page that already insets itself, as the agent
/// editor's list does.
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

/// A note under a control: what the value picked does, or why it cannot be
/// changed. Muted, as a header's description is, and inset as a row is.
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
