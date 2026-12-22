import "package:flutter/material.dart";

/// The head of a page about one thing: its face, its name, [standfirst] and
/// [action].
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
