import "dart:math" as math;

import "package:flutter/material.dart";

/// The marketplace's sheet as a newspaper's column: [slivers] at a measure
/// a line can be read at, centred on a wide sheet and edge to edge, less a
/// margin, on a narrow one.
class ReadingColumn extends StatelessWidget {
  const ReadingColumn({super.key, required this.slivers});

  final List<Widget> slivers;

  /// The widest a line of the column runs.
  static const measure = 760.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            math.max(16, (box.maxWidth - measure) / 2),
            8,
            math.max(16, (box.maxWidth - measure) / 2),
            24,
          ),
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
      ],
    ),
  );
}

/// A section of the column, as a newspaper heads one: its name in the title
/// face, how many it holds at the far end, and a hairline under both.
class MarketplaceHeading extends StatelessWidget {
  const MarketplaceHeading(this.title, {super.key, this.count});

  final String title;

  /// Said as the caller says it ("3", "2 skills"); none is no count.
  final String? count;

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
                  count,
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

/// The head of a page about one thing — an entry, a collection: its face,
/// its name as the headline, who made it or what it holds under that, and
/// [standfirst], the words that say what it is, set apart in the body face.
/// [action] is what the page does about it, under the words: Install.
class Masthead extends StatelessWidget {
  const Masthead({
    super.key,
    required this.face,
    required this.title,
    this.byline,
    this.badge,
    this.standfirst,
    this.action,
  });

  final Widget face;
  final String title;
  final String? byline;
  final Widget? badge;
  final String? standfirst;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final faint = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              face,
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.headlineSmall),
                    if (byline case final byline?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          byline,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: faint,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (badge case final badge?)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 6),
                  child: badge,
                ),
            ],
          ),
          if (standfirst case final words? when words.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                words,
                style: theme.textTheme.bodyLarge?.copyWith(color: faint),
              ),
            ),
          if (action case final action?)
            Padding(padding: const EdgeInsets.only(top: 20), child: action),
        ],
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
  const Fact(this.label, this.text) : onOpen = null;

  /// [text] in the accent, since it acts: it opens [onOpen].
  const Fact.link(this.label, this.text, VoidCallback this.onOpen);

  final String label;
  final String text;
  final VoidCallback? onOpen;

  Widget value(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    final open = onOpen;
    if (open == null) return Text(text, style: style);
    final accent = theme.colorScheme.primary;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: InkWell(
        onTap: open,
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
