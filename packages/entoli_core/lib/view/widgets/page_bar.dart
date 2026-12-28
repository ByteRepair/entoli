import "package:flutter/material.dart";

import "../translation.dart";
import "discard_guard.dart";
import "drawer_route.dart" show InDrawer;

class PageBar extends StatelessWidget implements PreferredSizeWidget {
  const PageBar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading = PageLeading.back,
    this.onBack,
    this.actions = const [],
    this.bottom,
  });

  final String title;
  final String? subtitle;
  final PageLeading leading;

  /// What leaving runs, in place of the back key.
  final VoidCallback? onBack;
  final List<PageAction> actions;
  final PreferredSizeWidget? bottom;

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) => AppBar(
    automaticallyImplyLeading: leading != PageLeading.none,
    leading: switch (leading) {
      PageLeading.close => const DiscardButton(),
      PageLeading.back when InDrawer.of(context) => CloseButton(
        onPressed: onBack,
      ),
      PageLeading.back when onBack != null => BackButton(onPressed: onBack),
      PageLeading.back || PageLeading.none => null,
    },
    title: subtitle == null
        ? Text(title, overflow: TextOverflow.ellipsis)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, overflow: TextOverflow.ellipsis),
              Text(
                subtitle!,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
    actions: [for (final action in actions) action.build(context)],
    bottom: bottom,
  );
}

/// How a page is left: back to the one under it, or closed (`DiscardGuard`
/// asking first).
enum PageLeading {
  back,
  close,

  /// Nothing: a page left only by its own actions.
  none,
}

/// One of a page's buttons, drawn by whichever bar the page has: its
/// [AppBar], or the window's title bar.
sealed class PageAction {
  const PageAction();

  const factory PageAction.icon({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) = PageIconAction;

  /// [prominent] is the page's one action, in the accent's fill.
  const factory PageAction.text({
    required String label,
    required VoidCallback? onPressed,
    bool prominent,
  }) = PageTextAction;

  const factory PageAction.menu({
    IconData? icon,
    required String label,
    required List<PageMenuItem> items,
  }) = PageMenuAction;

  /// Needs an icon; a [PageMenuItem.checked] item is drawn selected or not.
  const factory PageAction.item(PageMenuItem item) = PageItemAction;

  /// [items] as buttons where the bar has the room ([spread]), else folded
  /// into a menu, drawn with [icon] where it is given.
  const factory PageAction.overflow({
    required List<PageMenuItem> items,
    required bool spread,
    IconData? icon,
  }) = PageOverflowAction;

  /// Drawn as a widget, for a bar that is not a [PageBar] to lay its own
  /// actions out itself.
  Widget build(BuildContext context);
}

/// One choice of a [PageAction.menu].
class PageMenuItem {
  const PageMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.hint,
    this.checked,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData? icon;

  /// Drawn after the label, quieter: a key or a trigger.
  final String? hint;

  /// Ticked or not, for a choice that turns something on and off; null for
  /// one that does a thing.
  final bool? checked;
  final bool enabled;
}

class PageIconAction extends PageAction {
  const PageIconAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) =>
      IconButton(icon: Icon(icon), tooltip: label, onPressed: onPressed);
}

class PageTextAction extends PageAction {
  const PageTextAction({
    required this.label,
    required this.onPressed,
    this.prominent = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool prominent;

  @override
  Widget build(BuildContext context) => prominent
      ? Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton(onPressed: onPressed, child: Text(label)),
        )
      : TextButton(onPressed: onPressed, child: Text(label));
}

class PageMenuAction extends PageAction {
  const PageMenuAction({this.icon, required this.label, required this.items});

  final IconData? icon;
  final String label;
  final List<PageMenuItem> items;

  @override
  Widget build(BuildContext context) =>
      PageMenuButton(icon: icon, label: label, items: items);
}

class PageMenuButton extends StatelessWidget {
  const PageMenuButton({
    super.key,
    this.icon,
    required this.label,
    required this.items,
    this.iconSize,
  });

  final IconData? icon;
  final String label;
  final List<PageMenuItem> items;
  final double? iconSize;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    icon: icon == null ? null : Icon(icon),
    iconSize: iconSize,
    tooltip: label,
    onSelected: (run) => run(),
    itemBuilder: (context) => [
      for (final item in items)
        if (item.checked case final checked?)
          CheckedPopupMenuItem(
            checked: checked,
            enabled: item.enabled,
            value: item.onSelected,
            child: Text(item.label),
          )
        else
          PopupMenuItem(
            enabled: item.enabled,
            value: item.onSelected,
            child: ListTile(
              leading: item.icon == null ? null : Icon(item.icon),
              title: Text(item.label),
              trailing: item.hint == null ? null : _Hint(item.hint!),
              contentPadding: EdgeInsets.zero,
            ),
          ),
    ],
  );
}

class PageItemAction extends PageAction {
  const PageItemAction(this.item);

  final PageMenuItem item;

  @override
  Widget build(BuildContext context) => _ItemButton(item);
}

class PageOverflowAction extends PageAction {
  const PageOverflowAction({
    required this.items,
    required this.spread,
    this.icon,
  });

  final List<PageMenuItem> items;
  final bool spread;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (spread)
        for (final item in items) _ItemButton(item)
      else if (items.isNotEmpty)
        PageMenuAction(
          icon: icon,
          label: context.tr.view.more,
          items: items,
        ).build(context),
    ],
  );
}

class _ItemButton extends StatelessWidget {
  const _ItemButton(this.item);

  final PageMenuItem item;

  // An app bar's icon colour reaches its buttons as one colour for every
  // state, so the selected one is given here, where the button's own style
  // wins over it.
  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(item.icon),
    style: ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
    ),
    tooltip: item.label,
    isSelected: item.checked,
    onPressed: item.enabled ? item.onSelected : null,
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
