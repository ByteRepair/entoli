import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/chat_search.dart" show searchNeedle;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/marketplace/groups.dart";
import "../../app/marketplace/marketplace.dart";
import "../../app/marketplace/preview.dart";
import "../../core/l10n/translation.dart";
import "../widgets/nothing.dart";
import "marketplace_entry_preview.dart";
import "marketplace_layout.dart";
import "marketplace_rows.dart";
import "marketplace_tags.dart";
import "unreachable.dart";
import "../widgets/reading_page.dart";

/// Open the marketplace: the sidebar's tile and the app menu.
void openMarketplace(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const MarketplacePage()));

/// The kinds that are tabs, in tab order.
const _tabs = [CompletionKind.skill, CompletionKind.agent];

/// The marketplace: what the site ships, Skills or Agents over its tabs,
/// each a column of its collections, then every entry in none. The search
/// box over the tabs matches names and descriptions and reaches into the
/// collections; the filter beside it ticks the tab's tags. See
/// `packages/entoli_app/lib/app/marketplace/AGENTS.md`.
class MarketplacePage extends ConsumerStatefulWidget {
  const MarketplacePage({super.key});

  @override
  ConsumerState<MarketplacePage> createState() => _MarketplacePageState();
}

class _MarketplacePageState extends ConsumerState<MarketplacePage>
    with SingleTickerProviderStateMixin {
  late final _tabController = TabController(length: _tabs.length, vsync: this)
    ..addListener(() => setState(() {}));
  final _search = TextEditingController();

  /// The tabs listen to this rather than the page rebuilding on a keystroke.
  final _query = ValueNotifier("");

  /// The tags ticked per tab, kept here because the tabs outlive the picker
  /// that ticks them.
  final _tagged = {for (final kind in _tabs) kind: ValueNotifier(<String>{})};

  @override
  void initState() {
    super.initState();
    _search.addListener(() => _query.value = _search.text);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _search.dispose();
    _query.dispose();
    for (final ticked in _tagged.values) {
      ticked.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kind = _tabs[_tabController.index];
    final listing = ref.watch(marketplaceEntriesProvider(kind)).value;
    // The tags filter the front page's entries alone.
    final tags = listing == null
        ? const <(String, int)>[]
        : tagsOf(grouped(listing).$1);
    return DeskScaffold(
      appBar: PageBar(
        title: context.tr.shell.marketplace,
        // Sections of the paper, as a newspaper's are: set to the left.
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerHeight: 0,
          tabs: [
            for (final kind in _tabs) Tab(text: kind.label.said(context.tr)),
          ],
        ),
      ),
      header: MarketplaceFilterBar(
        search: _search,
        tags: tags,
        ticked: _tagged[kind]!,
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          for (final kind in _tabs)
            _Tab(kind: kind, query: _query, tagged: _tagged[kind]!),
        ],
      ),
    );
  }
}

/// A tab keeps itself mounted across a flip: without it the autoDispose
/// list under the tab left is disposed, and every flip fetched it again.
class _Tab extends ConsumerStatefulWidget {
  const _Tab({required this.kind, required this.query, required this.tagged});

  final CompletionKind kind;
  final ValueNotifier<String> query;
  final ValueNotifier<Set<String>> tagged;

  @override
  ConsumerState<_Tab> createState() => _TabState();
}

class _TabState extends ConsumerState<_Tab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final kind = widget.kind;
    return switch (ref.watch(marketplaceEntriesProvider(kind))) {
      AsyncValue(hasValue: true, :final value?) => ListenableBuilder(
        listenable: Listenable.merge([widget.query, widget.tagged]),
        builder: (context, _) => _FrontPage(
          kind: kind,
          listing: value,
          query: widget.query.value,
          tagged: widget.tagged.value,
        ),
      ),
      AsyncValue(:final error?) => Unreachable(
        detail: "$error",
        onRetry: () => ref.invalidate(marketplaceEntriesProvider(kind)),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

/// One tab's column. With no query: the collections, then the entries in
/// none, under a heading where there are collections to set them apart
/// from. With one: the collections that match, the front page's matching
/// entries, and each collection's matching members under its name.
class _FrontPage extends StatelessWidget {
  const _FrontPage({
    required this.kind,
    required this.listing,
    required this.query,
    required this.tagged,
  });

  final CompletionKind kind;
  final MarketplaceListing listing;
  final String query;
  final Set<String> tagged;

  @override
  Widget build(BuildContext context) {
    if (listing.entries.isEmpty) {
      return Nothing(switch (kind) {
        CompletionKind.skill => context.tr.library.theMarketplaceListsNoSkills,
        CompletionKind.agent => context.tr.library.theMarketplaceListsNoAgents,
      });
    }
    final (front, collections) = grouped(listing);
    final shownFront = entriesMatching(front, query, tagged);
    if (searchNeedle(query).isEmpty) {
      return ReadingColumn(
        slivers: [
          if (collections.isNotEmpty) ..._collections(context, collections),
          if (front.isNotEmpty) ...[
            // A heading that separates nothing is no heading at all.
            if (collections.isNotEmpty)
              _heading(kind.label.said(context.tr), shownFront.length),
            EntryRows(kind: kind, entries: shownFront),
          ],
        ],
      );
    }
    final matched = collectionsMatching(collections, query);
    final members = [
      for (final collection in collections)
        if (entriesMatching(collection.members, query, const {}) case final hits
            when hits.isNotEmpty)
          (collection, hits),
    ];
    if (shownFront.isEmpty && matched.isEmpty && members.isEmpty) {
      return Nothing(
        context.tr.library.nothingMatchesQuery(query: query.trim()),
      );
    }
    return ReadingColumn(
      slivers: [
        if (matched.isNotEmpty) ..._collections(context, matched),
        // Kept while a tag is ticked, so the ticks can be undone.
        if (shownFront.isNotEmpty || tagged.isNotEmpty) ...[
          _heading(kind.label.said(context.tr), shownFront.length),
          EntryRows(kind: kind, entries: shownFront),
        ],
        for (final (collection, hits) in members) ...[
          _heading(collection.name, hits.length),
          EntryRows(kind: kind, entries: hits),
        ],
      ],
    );
  }

  List<Widget> _collections(
    BuildContext context,
    List<MarketplaceCollection> shown,
  ) => [
    _heading(context.tr.library.collections, shown.length),
    SliverToBoxAdapter(
      child: CollectionCards(
        kind: kind,
        collections: shown,
        onOpen: (collection) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                MarketplaceCollectionPage(kind: kind, collection: collection),
          ),
        ),
      ),
    ),
  ];
}

/// [entries] as [EntryRow]s parted by hairlines, or a line saying none
/// passed the filters: a sliver of a [ReadingColumn].
class EntryRows extends StatelessWidget {
  const EntryRows({super.key, required this.kind, required this.entries});

  final CompletionKind kind;
  final List<MarketplaceEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Nothing(context.tr.library.nothingMatchesHere),
        ),
      );
    }
    return SliverList.separated(
      itemCount: entries.length,
      // Under the words, past the face.
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 58),
      itemBuilder: (context, i) => EntryRow(
        entry: entries[i],
        kind: kind,
        onTap: () =>
            openMarketplaceEntry(context, kind: kind, entry: entries[i]),
      ),
    );
  }
}

Widget _heading(String title, int count) =>
    SliverToBoxAdapter(child: ReadingHeading(title, count: count));

/// One collection's members, searched and filtered by tag on their own.
/// Handed the members already fetched, so it fetches nothing.
class MarketplaceCollectionPage extends StatefulWidget {
  const MarketplaceCollectionPage({
    super.key,
    required this.kind,
    required this.collection,
  });

  final CompletionKind kind;
  final MarketplaceCollection collection;

  @override
  State<MarketplaceCollectionPage> createState() =>
      _MarketplaceCollectionPageState();
}

class _MarketplaceCollectionPageState extends State<MarketplaceCollectionPage> {
  final _search = TextEditingController();
  final _tagged = ValueNotifier(<String>{});
  late final _tags = tagsOf(widget.collection.members);

  @override
  void dispose() {
    _search.dispose();
    _tagged.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final collection = widget.collection;
    return DeskScaffold(
      appBar: PageBar(
        title: collection.name,
        subtitle: context.tr.library.marketplaceKind(
          kind: kind.label.said(context.tr),
        ),
      ),
      header: MarketplaceFilterBar(
        search: _search,
        tags: _tags,
        ticked: _tagged,
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([_search, _tagged]),
        builder: (context, _) {
          final shown = entriesMatching(
            collection.members,
            _search.text,
            _tagged.value,
          );
          return ReadingColumn(
            slivers: [
              SliverToBoxAdapter(
                child: Masthead(
                  face: MarketplaceFace(
                    slug: collection.slug,
                    icon: Icons.folder_outlined,
                    size: 56,
                  ),
                  title: collection.name,
                  byline: countOf(context.tr, kind, collection.members.length),
                  badge: collection.external
                      ? LabelPill(externalBadge.said(context.tr))
                      : null,
                  standfirst: collection.summary,
                ),
              ),
              _heading(kind.label.said(context.tr), shown.length),
              EntryRows(kind: kind, entries: shown),
            ],
          );
        },
      ),
    );
  }
}
