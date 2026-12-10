import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:entoli_core/model/chat_search.dart" show searchNeedle;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../core/l10n/phrases.dart";
import "../widgets/nothing.dart";
import "../widgets/search_field.dart";
import "../widgets/reading_page.dart";

/// [tags], ticked into [ticked].
void openTagPicker(
  BuildContext context,
  List<(String, int)> tags,
  ValueNotifier<Set<String>> ticked,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MarketplaceTagPickerPage(tags: tags, ticked: ticked),
  ),
);

/// A marketplace page's header on the desk: the search box, the way to its
/// tags beside it where any tag narrows the list, and each tag ticked as a
/// chip under both, so what filters the list is in sight and undone in one
/// tap.
class MarketplaceFilterBar extends StatelessWidget {
  const MarketplaceFilterBar({
    super.key,
    required this.search,
    required this.tags,
    required this.ticked,
  });

  final TextEditingController search;

  /// `tagsOf`'s answer; empty is a list no tag narrows.
  final List<(String, int)> tags;
  final ValueNotifier<Set<String>> ticked;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: ticked,
    builder: (context, ticks, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: SearchField(
                controller: search,
                hint: context.tr(CommonPhrase.search),
                padding: EdgeInsets.zero,
              ),
            ),
            if (tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: IconButton(
                  icon: Badge(
                    isLabelVisible: ticks.isNotEmpty,
                    label: Text("${ticks.length}"),
                    child: const Icon(Icons.filter_list),
                  ),
                  tooltip: context.tr(LibraryPhrase.filterByTag),
                  onPressed: () => openTagPicker(context, tags, ticked),
                ),
              ),
          ],
        ),
        if (ticks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in ticks)
                  InputChip(
                    label: Text(tag),
                    visualDensity: VisualDensity.compact,
                    deleteButtonTooltipMessage: context.tr(
                      LibraryPhrase.removeTag,
                      {"tag": tag},
                    ),
                    onDeleted: () => ticked.value = ticks.difference({tag}),
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// A list's tags, ticked to filter it: an entry shows only carrying every
/// tag ticked. The ticks are the list's own notifier, so the list behind is
/// already filtered when this page is popped. Each tag is a chip saying how
/// many entries carry it, and the tags are searched by name.
class MarketplaceTagPickerPage extends StatefulWidget {
  const MarketplaceTagPickerPage({
    super.key,
    required this.tags,
    required this.ticked,
  });

  /// `tagsOf`'s answer: every tag that narrows the list, with its count.
  final List<(String, int)> tags;

  final ValueNotifier<Set<String>> ticked;

  @override
  State<MarketplaceTagPickerPage> createState() =>
      _MarketplaceTagPickerPageState();
}

class _MarketplaceTagPickerPageState extends State<MarketplaceTagPickerPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
    valueListenable: widget.ticked,
    builder: (context, ticks, _) => DeskScaffold(
      appBar: PageBar(
        title: context.tr(LibraryPhrase.tags),
        actions: [
          if (ticks.isNotEmpty)
            PageAction.text(
              label: context.tr(LibraryPhrase.clear),
              onPressed: () => widget.ticked.value = {},
            ),
        ],
      ),
      header: widget.tags.isEmpty
          ? null
          : SearchField(
              controller: _search,
              hint: context.tr(LibraryPhrase.searchTags),
              padding: EdgeInsets.zero,
            ),
      body: widget.tags.isEmpty
          ? Nothing(context.tr(LibraryPhrase.noTagNarrowsThisList))
          : ListenableBuilder(
              listenable: _search,
              builder: (context, _) => _chips(ticks),
            ),
    ),
  );

  Widget _chips(Set<String> ticks) {
    final needle = searchNeedle(_search.text);
    final shown = [
      for (final tag in widget.tags)
        if (tag.$1.toLowerCase().contains(needle)) tag,
    ];
    if (shown.isEmpty) {
      return Nothing(
        context.tr(LibraryPhrase.noTagMatchesSearch, {
          "search": _search.text.trim(),
        }),
      );
    }
    return ReadingColumn(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (tag, count) in shown)
                  _TagChip(
                    tag: tag,
                    count: count,
                    ticked: ticks.contains(tag),
                    onChanged: (on) => widget.ticked.value = on
                        ? {...ticks, tag}
                        : ticks.difference({tag}),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One tag to tick, with how many entries carry it after its name, quieter.
class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.tag,
    required this.count,
    required this.ticked,
    required this.onChanged,
  });

  final String tag;
  final int count;
  final bool ticked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilterChip(
      selected: ticked,
      onSelected: onChanged,
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tag),
          const SizedBox(width: 6),
          Text(
            "$count",
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
