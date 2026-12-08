import "package:flutter/material.dart";

import "page_bar.dart" show PageMenuItem;
import "side_panel_frame.dart" show SidePanelFrame;

/// The top of a [SidePanelFrame]'s panel on a pushed page: the way out and
/// the title, and nothing else.
class SidePanelHeader extends StatelessWidget {
  const SidePanelHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
    child: Row(
      children: [
        const BackButton(),
        Expanded(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );
}

/// The bar under a [SidePanelHeader], over a hairline: [actions] first, each
/// labelled where the panel is wide enough and, where [foldLabels], an icon
/// named by its tooltip where it is docked beside a page; then [children] as
/// they are.
class SidePanelBar extends StatelessWidget {
  const SidePanelBar({
    super.key,
    this.actions = const [],
    this.children = const [],
    this.foldLabels = true,
  });

  /// The narrowest bar whose actions keep their labels.
  static const labelledWidth = 320.0;

  /// Each needs an icon.
  final List<PageMenuItem> actions;
  final List<Widget> children;

  /// Whether the actions drop their labels in a narrow panel. Off for a bar
  /// whose labels fit beside a page anyway.
  final bool foldLabels;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final labelled = !foldLabels || box.maxWidth >= labelledWidth;
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              for (final action in actions) _button(action, labelled),
              ...children,
            ],
          ),
        ),
      );
    },
  );

  Widget _button(PageMenuItem action, bool labelled) {
    final onPressed = action.enabled ? action.onSelected : null;
    return labelled
        ? TextButton.icon(
            icon: Icon(action.icon, size: 18),
            label: Text(action.label),
            onPressed: onPressed,
          )
        : IconButton(
            icon: Icon(action.icon),
            iconSize: 18,
            tooltip: action.label,
            onPressed: onPressed,
          );
  }
}
