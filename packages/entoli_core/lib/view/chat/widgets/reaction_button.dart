import "package:flutter/material.dart";

import "../../../model/reaction.dart";
import "../../translation.dart";
import "../../widgets/action_icon.dart";
import "../../widgets/anchored_menu.dart";

class ReactionButton extends StatelessWidget {
  const ReactionButton({
    super.key,
    required this.onReact,
    this.chosen = const [],
  });

  final ValueChanged<Reaction> onReact;

  final List<String> chosen;

  Future<void> _pick(BuildContext context) async {
    final picked = await showAnchoredPopup<Reaction>(
      context,
      (_) => _Strip(chosen: chosen),
    );
    if (picked != null && context.mounted) onReact(picked);
  }

  @override
  Widget build(BuildContext context) => ActionIcon(
    icon: Icons.add_reaction_outlined,
    tooltip: context.tr.view.react,
    onPressed: () => _pick(context),
  );
}

class _Strip extends StatelessWidget {
  const _Strip({required this.chosen});

  final List<String> chosen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 3,
      shape: const StadiumBorder(),
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final reaction in Reaction.values)
              IconButton(
                tooltip: reaction.label.said(context.tr),
                isSelected: chosen.contains(reaction.emoji),
                onPressed: () => Navigator.pop(context, reaction),
                style:
                    IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      fixedSize: const Size.square(40),
                      padding: EdgeInsets.zero,
                    ).copyWith(
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? scheme.secondaryContainer
                            : null,
                      ),
                    ),
                icon: Text(
                  reaction.emoji,
                  style: const TextStyle(fontSize: 22),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
