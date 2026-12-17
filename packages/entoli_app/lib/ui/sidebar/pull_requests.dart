import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/translation.dart";

/// How a pull request in one state is drawn and said.
final class _Look {
  const _Look({
    required this.colour,
    required this.label,
    required this.numbered,
    this.icon = Icons.fork_right,
  });

  factory _Look.of(BuildContext context, PullRequestState state) {
    final tr = context.tr.shell;
    return switch (state) {
      PullRequestState.open => _Look(
        colour: Edition.of(context).success,
        label: tr.prOpen,
        numbered: tr.pullRequestOpen.call,
      ),
      PullRequestState.merged => _Look(
        colour: Edition.of(context).merged,
        label: tr.prMerged,
        numbered: tr.pullRequestMerged.call,
        icon: Icons.merge,
      ),
      PullRequestState.closed => _Look(
        colour: Theme.of(context).colorScheme.onSurfaceVariant,
        label: tr.prClosed,
        numbered: tr.pullRequestClosed.call,
      ),
    };
  }

  final Color colour;
  final IconData icon;

  /// The state alone, and with the number of the pull request in it.
  final String label;
  final String Function({required Object number}) numbered;
}

/// A chat's pull requests on its row: one glyph and how many there are, in
/// the look of the one with most left to do.
class PullRequestsBadge extends StatelessWidget {
  const PullRequestsBadge(this.pullRequests, {super.key});

  final List<PullRequest> pullRequests;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = _Look.of(
      context,
      PullRequestState.values.firstWhere(
        (state) => pullRequests.any((pr) => pr.state == state),
      ),
    );
    final description = [
      for (final pr in pullRequests)
        _Look.of(context, pr.state).numbered(number: pr.number),
    ].join("\n");
    return Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: Semantics(
        label: description,
        excludeSemantics: true,
        child: Padding(
          // The count hangs over the glyph's corner, and takes no room itself.
          padding: const EdgeInsets.only(right: 8),
          child: Badge(
            label: Text("${pullRequests.length}"),
            backgroundColor: look.colour,
            textColor: theme.colorScheme.surface,
            textStyle: theme.textTheme.labelSmall?.copyWith(
              fontSize: 8,
              height: 1,
              fontWeight: FontWeight.w700,
            ),
            largeSize: 11,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            offset: const Offset(9, -5),
            child: Icon(look.icon, size: 14, color: look.colour),
          ),
        ),
      ),
    );
  }
}

/// A pull request in its chat's menu, opening its page.
class PullRequestMenuItem<T> extends PopupMenuItem<T> {
  PullRequestMenuItem(
    PullRequest pullRequest, {
    super.key,
    required void Function(Uri page) onOpen,
  }) : super(
         onTap: () => onOpen(Uri.parse(pullRequest.url)),
         child: _PullRequestRow(pullRequest),
       );

  /// One for each of [pullRequests], ruled off from what the menu has below;
  /// nothing where there are none.
  static List<PopupMenuEntry<T>> section<T>(
    List<PullRequest> pullRequests, {
    required void Function(Uri page) onOpen,
  }) => [
    for (final pr in pullRequests) PullRequestMenuItem(pr, onOpen: onOpen),
    if (pullRequests.isNotEmpty) const PopupMenuDivider(),
  ];
}

/// The title, over the state, repository and number, with the size of the
/// diff at the end.
class _PullRequestRow extends StatelessWidget {
  const _PullRequestRow(this.pullRequest);

  final PullRequest pullRequest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(pullRequest.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Row(
                    spacing: 6,
                    children: [
                      _StateLabel(pullRequest.state),
                      Flexible(
                        child: Text(
                          pullRequest.repository,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text("#${pullRequest.number}"),
                    ],
                  ),
                ),
                _DiffSize(pullRequest),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StateLabel extends StatelessWidget {
  const _StateLabel(this.state);

  final PullRequestState state;

  @override
  Widget build(BuildContext context) {
    final look = _Look.of(context, state);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.colour.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(Corners.row),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: Text(look.label, style: TextStyle(color: look.colour)),
      ),
    );
  }
}

/// Lines added in green, and removed in red.
class _DiffSize extends StatelessWidget {
  const _DiffSize(this.pullRequest);

  final PullRequest pullRequest;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Text(
        "+${pullRequest.additions}",
        style: TextStyle(color: Edition.of(context).success),
      ),
      Text(
        "−${pullRequest.deletions}",
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ],
  );
}
