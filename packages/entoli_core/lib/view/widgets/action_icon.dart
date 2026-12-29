import "package:flutter/material.dart";

class ActionIcon extends StatelessWidget {
  const ActionIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.iconSize = 16,
    this.size = const Size(32, height),
  });

  /// Also the height the actions row keeps whether or not anything is in it,
  /// so the conversation does not shift as the icons appear.
  static const height = 28.0;

  final IconData icon;
  final String tooltip;

  /// Null is the dead form — an arrow at either end of the threads, which
  /// stays where it is rather than letting the row close up around it.
  final VoidCallback? onPressed;

  /// The glyph's size, and the button's own, for a row taller than the
  /// actions row under a message.
  final double iconSize;
  final Size size;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon, size: iconSize),
    tooltip: tooltip,
    onPressed: onPressed,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    constraints: BoxConstraints.tightFor(
      width: size.width,
      height: size.height,
    ),
  );
}
