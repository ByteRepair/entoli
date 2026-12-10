import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../model/cards/search_results.dart";
import "../../../model/l10n/phrases.dart";
import "../../../model/web_search.dart" show SearchHit;
import "../../../transcript/handoff.dart" show linkOpenerProvider;
import "../../translation.dart";
import "card_frame.dart";
import "card_renderer.dart";

class SearchRenderer extends CardRenderer<SearchResults> {
  const SearchRenderer() : super(SearchResults.kindName, SearchResults.from);

  @override
  Widget build(BuildContext context, SearchResults data) => SearchCard(data);
}

/// The first few results as links, the rest behind "Show more".
class SearchCard extends StatefulWidget {
  const SearchCard(this.results, {super.key});

  final SearchResults results;

  @override
  State<SearchCard> createState() => _SearchCardState();
}

class _SearchCardState extends State<SearchCard> {
  static const _folded = 4;

  var _open = false;

  @override
  Widget build(BuildContext context) {
    final hits = widget.results.hits;
    final shown = _open ? hits : hits.take(_folded).toList();
    final hidden = hits.length - shown.length;
    return CardFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, hit) in shown.indexed) ...[
            if (i > 0) const CardRule(),
            _HitRow(hit),
          ],
          if (hidden > 0)
            TextButton(
              onPressed: () => setState(() => _open = true),
              child: Text(
                context.tr(ViewPhrase.showHiddenMore, {"hidden": hidden}),
              ),
            ),
        ],
      ),
    );
  }
}

/// One result: where it is, its title as the link, and what it says.
class _HitRow extends ConsumerWidget {
  const _HitRow(this.hit);

  final SearchHit hit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final url = Uri.tryParse(hit.url);
    final host = hit.host.isNotEmpty ? hit.host : url?.host ?? "";
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: url == null || !url.hasScheme
          ? null
          : () => ref.read(linkOpenerProvider).open(context, url),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (host.isNotEmpty)
            Text(
              host,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: muted),
            ),
          Text(
            hit.title,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          if (hit.snippet.isNotEmpty)
            Text(
              hit.snippet,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
        ],
      ),
    );
  }
}
