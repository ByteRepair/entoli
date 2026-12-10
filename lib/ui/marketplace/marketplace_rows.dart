import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/formatting.dart" show safeCut;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/view/bot_avatar/bot_avatar_view.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/paper.dart";

import "../../app/marketplace/face.dart";
import "../../app/marketplace/groups.dart";
import "../../app/marketplace/marketplace.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../widgets/reading_page.dart";

/// What an entry or a collection of another repository's says it is.
const externalBadge = LibraryPhrase.external;

/// How many [kind] there are, as a heading or a card says it.
String countOf(Translation tr, CompletionKind kind, int n) => switch (kind) {
  CompletionKind.skill => tr.count(
    n,
    LibraryPhrase.nSkill,
    LibraryPhrase.nSkills,
  ),
  CompletionKind.agent => tr.count(
    n,
    LibraryPhrase.nAgent,
    LibraryPhrase.nAgents,
  ),
};

/// [text] cut at a word to about two lines of a row.
String _short(String text, [int max = 140]) {
  if (text.length <= max) return text;
  final cut = text.lastIndexOf(" ", max);
  return "${safeCut(text, cut > max ~/ 2 ? cut : max).trimRight()}…";
}

/// What is known of [entry], for a [FactTable]: who made it, its version,
/// its tags and where its source is. An entry a link carried knows little.
List<Fact> entryFacts(
  MarketplaceEntry entry,
  T Function<T>(ProviderListenable<T> provider) read,
) {
  final tr = read(translationProvider);
  final authors = entry.authors;
  return [
    if (authors.isNotEmpty)
      Fact(
        tr(authors.length == 1 ? LibraryPhrase.author : LibraryPhrase.authors),
        authors.join(", "),
      ),
    if (entry.version case final version?)
      Fact(tr(LibraryPhrase.version), version),
    if (entry.tags.isNotEmpty)
      Fact(tr(LibraryPhrase.tags), entry.tags.join(", ")),
    if (entry.location case final location?)
      Fact.link(
        tr(LibraryPhrase.source),
        "${location.repo}/${location.dir}",
        (context) => read(linkOpenerProvider).open(context, location.page),
      ),
  ];
}

/// A row's face: a still Bot Avatar picked from [slug], or the kind's icon
/// until the presets load. Stills, since a list of hundreds of live faces is
/// a ticker a row.
class MarketplaceFace extends ConsumerWidget {
  const MarketplaceFace({
    super.key,
    required this.slug,
    required this.icon,
    this.size = 40,
  });

  final String slug;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presets = ref.watch(botAvatarPresetsProvider).value ?? const [];
    if (marketplaceFace(slug, presets) case final spec?) {
      return BotAvatarView(spec: spec, size: size, animate: false);
    }
    return SizedBox.square(
      dimension: size,
      child: Icon(
        icon,
        size: size * 0.6,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

IconData kindIcon(CompletionKind kind) => switch (kind) {
  CompletionKind.skill => Icons.extension,
  CompletionKind.agent => Icons.person_outline,
};

/// Who made it, quiet under the title: the accent is for what acts.
class MarketplaceByline extends StatelessWidget {
  const MarketplaceByline(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// One entry of a column, for scanning: its face, its name, who made it and
/// the version, and the description cut short. A line of the index rather
/// than a box: rows are parted by hairlines ([EntryRows]), not cards.
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.entry,
    required this.kind,
    required this.onTap,
  });

  final MarketplaceEntry entry;
  final CompletionKind kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byline = [
      ?entry.byline(context.tr),
      if (entry.version case final version?) "v$version",
    ].join(" · ");
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Corners.row),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MarketplaceFace(slug: entry.slug, icon: kindIcon(kind)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.name,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (entry.external)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: LabelPill(context.tr(externalBadge)),
                        ),
                    ],
                  ),
                  if (byline.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: MarketplaceByline(byline),
                    ),
                  if (entry.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _short(entry.description),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Collections as cards, up to three across.
class CollectionCards extends StatelessWidget {
  const CollectionCards({
    super.key,
    required this.kind,
    required this.collections,
    required this.onOpen,
  });

  final CompletionKind kind;
  final List<MarketplaceCollection> collections;
  final void Function(MarketplaceCollection collection) onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final across = (box.maxWidth / 240).floor().clamp(
        1,
        collections.length.clamp(1, 3),
      );
      final width = (box.maxWidth - gap * (across - 1)) / across;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final collection in collections)
              SizedBox(
                width: width,
                child: CollectionCard(
                  kind: kind,
                  collection: collection,
                  onTap: () => onOpen(collection),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// A collection on the front page: paper lifted off the sheet by the
/// edition's shadow, the depth the sidebar's picked row has, rather than a
/// box drawn flat on the paper. Its name in the title face over what it
/// holds, and its summary.
class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.kind,
    required this.collection,
    required this.onTap,
  });

  final CompletionKind kind;
  final MarketplaceCollection collection;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Paper(
      radius: Corners.card,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MarketplaceFace(
                    slug: collection.slug,
                    icon: Icons.folder_outlined,
                  ),
                  const Spacer(),
                  if (collection.external) LabelPill(context.tr(externalBadge)),
                ],
              ),
              const SizedBox(height: 12),
              Text(collection.name, style: theme.textTheme.titleMedium),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: MarketplaceByline(
                  countOf(context.tr, kind, collection.members.length),
                ),
              ),
              if (collection.summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    collection.summary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
