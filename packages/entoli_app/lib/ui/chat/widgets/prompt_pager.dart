import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";

/// One prompt of several: its name under the pointer, and whether it has its
/// answer.
typedef PromptPage = ({String name, bool answered});

/// Several prompts shown one at a time, and the way between them. The question
/// panel and the approvals each have one, drawn by [PromptIndicator] and
/// [PromptArrows]. With one prompt there is nowhere to go and neither is drawn.
class PromptPager {
  const PromptPager({
    required this.pages,
    required this.at,
    required this.onGoTo,
  });

  final List<PromptPage> pages;

  /// The page on screen.
  final int at;
  final ValueChanged<int> onGoTo;

  bool get several => pages.length > 1;

  /// Null at either end rather than wrapping round, the way the arrows under a
  /// message with several threads are.
  VoidCallback? get back => at > 0 ? () => onGoTo(at - 1) : null;
  VoidCallback? get next => at < pages.length - 1 ? () => onGoTo(at + 1) : null;
}

/// Which prompt this is: [label] in words, over a segment for each.
class PromptIndicator extends StatelessWidget {
  const PromptIndicator({super.key, required this.pager, required this.label});

  final PromptPager pager;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        _Segments(pager),
      ],
    );
  }
}

/// One segment per prompt: filled once it has an answer, and taller under the
/// one on screen. Tapping jumps, which is what makes an answer already given
/// something the user can go back and change.
///
/// The two facts are on two channels — colour for answered, height for where
/// you are — so neither is read out of the other.
class _Segments extends StatelessWidget {
  const _Segments(this.pager);

  final PromptPager pager;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A prompt paints its own background over the page's `Material`, so an
    // `InkWell` splashing on that one would splash underneath it. This is the
    // surface the ripple has to land on.
    return Material(
      type: MaterialType.transparency,
      child: Row(
        children: [
          for (final (i, page) in pager.pages.indexed)
            Expanded(
              child: Tooltip(
                message: page.name,
                child: InkWell(
                  onTap: () => pager.onGoTo(i),
                  // The bar itself is a few pixels tall, which nothing could
                  // hit; the row it sits in is what takes the tap.
                  child: SizedBox(
                    height: 20,
                    child: Center(
                      child: Container(
                        height: i == pager.at ? 6 : 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: page.answered
                              ? scheme.primary
                              : scheme.outline,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Back and Next, each dead where there is nothing that way.
class PromptArrows extends StatelessWidget {
  const PromptArrows(this.pager, {super.key});

  final PromptPager pager;

  /// So that neither takes the height a button would rather have.
  static final _compact = TextButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    minimumSize: Size.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton.icon(
        onPressed: pager.back,
        icon: const Icon(Icons.arrow_back, size: 16),
        label: Text(context.tr.common.back),
        style: _compact,
      ),
      TextButton.icon(
        onPressed: pager.next,
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.arrow_forward, size: 16),
        label: Text(context.tr.common.next),
        style: _compact,
      ),
    ],
  );
}
