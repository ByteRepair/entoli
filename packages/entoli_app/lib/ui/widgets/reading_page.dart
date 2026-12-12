import "dart:math" as math;

import "package:flutter/material.dart";
import "package:entoli_core/view/chat/widgets/transcript_row.dart"
    show readableWidth;

// The parts of a page about one thing, read rather than worked in: a
// marketplace entry, a collection, a skill.

/// A page about one thing as a newspaper's column: [slivers] at a measure
/// a line can be read at, centred on a wide sheet and edge to edge, less a
/// margin, on a narrow one.
class ReadingColumn extends StatelessWidget {
  const ReadingColumn({super.key, required this.slivers});

  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // The conversation's measure, so the app reads at one width.
      final side = math.max(16.0, (box.maxWidth - readableWidth) / 2);
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 8, side, 24),
            sliver: SliverMainAxisGroup(slivers: slivers),
          ),
        ],
      );
    },
  );
}

/// A section of a [ReadingColumn], as a newspaper heads one: its name in the title
/// face, how many it holds at the far end, and a hairline under both.
class ReadingHeading extends StatelessWidget {
  const ReadingHeading(this.title, {super.key, this.count});

  final String title;

  /// How many the section holds; none is no count.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              if (count case final count?)
                Text(
                  "$count",
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is known of a thing, as a newspaper's box of facts: a label in the
/// glance face, its value in the reading face, a hairline between rows.
class FactTable extends StatelessWidget {
  const FactTable({super.key, required this.facts});

  final List<Fact> facts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = BorderSide(color: theme.colorScheme.outlineVariant);
    return Column(
      children: [
        for (final (i, fact) in facts.indexed)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: i == 0 ? BorderSide.none : rule),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SizedBox(
                    width: 104,
                    child: Text(
                      fact.label,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(child: fact.value(context)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One row of a [FactTable]: plain words, or a link that opens elsewhere.
class Fact {
  const Fact(this.label, this.text, {String? key})
    : key = key ?? label,
      onOpen = null;

  /// [text] in the accent, since it acts: it opens [onOpen].
  const Fact.link(
    this.label,
    this.text,
    void Function(BuildContext context) this.onOpen,
  ) : key = label;

  final String label;

  /// What it is a fact of, whatever the language [label] is in: "author".
  final String key;
  final String text;
  final void Function(BuildContext context)? onOpen;

  Widget value(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    final open = onOpen;
    if (open == null) return Text(text, style: style);
    final accent = theme.colorScheme.primary;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: InkWell(
        onTap: () => open(context),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(text, style: style?.copyWith(color: accent)),
            ),
            const SizedBox(width: 4),
            Icon(Icons.open_in_new, size: 14, color: accent),
          ],
        ),
      ),
    );
  }
}

/// A word saying what a thing is, in a hairline pill since it does nothing:
/// a marketplace entry's External, a skill's Inherited.
class LabelPill extends StatelessWidget {
  const LabelPill(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      // The theme's chip outline, for a pill too small to be a chip.
      decoration: ShapeDecoration(
        shape: theme.chipTheme.shape ?? const StadiumBorder(),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
