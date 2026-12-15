import "package:flutter/material.dart";

/// How much a key stands out: at rest, engaged, or the one thing to press now.
enum DockWeight { line, wash, accent }

/// How a key is pressed.
sealed class DockPress {
  const DockPress();
}

final class Tapped extends DockPress {
  const Tapped(this.run);

  final VoidCallback run;
}

/// Doing its work for as long as it is down. On the pointer rather than a long
/// press: a gesture that has to be recognised first opens the microphone late,
/// and what is said until then nobody hears.
final class Held extends DockPress {
  const Held(this.run);

  final ValueChanged<bool> run;
}

/// One of the dock's keys, whichever way there is room to draw it.
class DockKey {
  const DockKey({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.press,
    this.weight = DockWeight.line,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final DockWeight weight;

  /// Null is a key with nothing to do now.
  final DockPress? press;

  VoidCallback? get _onPressed => switch (press) {
    Tapped(:final run) => run,
    // A button with nothing to press is a dead one, with no ink.
    Held() => () {},
    null => null,
  };

  Widget _pressable(Widget button) => Tooltip(
    message: tooltip,
    child: switch (press) {
      Held(:final run) => Listener(
        onPointerDown: (_) => run(true),
        onPointerUp: (_) => run(false),
        onPointerCancel: (_) => run(false),
        child: button,
      ),
      _ => button,
    },
  );
}

/// A key with its label beside its icon.
class DockButton extends StatelessWidget {
  const DockButton(this.dockKey, {super.key});

  final DockKey dockKey;

  static const _style = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
  );

  @override
  Widget build(BuildContext context) {
    final onPressed = dockKey._onPressed;
    final icon = Icon(dockKey.icon);
    final label = Text(
      dockKey.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return dockKey._pressable(switch (dockKey.weight) {
      DockWeight.line => OutlinedButton.icon(
        onPressed: onPressed,
        style: _style,
        icon: icon,
        label: label,
      ),
      DockWeight.wash => FilledButton.tonalIcon(
        onPressed: onPressed,
        style: _style,
        icon: icon,
        label: label,
      ),
      DockWeight.accent => FilledButton.icon(
        onPressed: onPressed,
        style: _style,
        icon: icon,
        label: label,
      ),
    });
  }
}

/// A key as its icon alone.
class DockIconButton extends StatelessWidget {
  const DockIconButton(this.dockKey, {super.key});

  final DockKey dockKey;

  @override
  Widget build(BuildContext context) {
    final onPressed = dockKey._onPressed;
    final icon = Icon(dockKey.icon, semanticLabel: dockKey.label);
    return dockKey._pressable(switch (dockKey.weight) {
      DockWeight.line => IconButton(onPressed: onPressed, icon: icon),
      DockWeight.wash => IconButton.filledTonal(
        onPressed: onPressed,
        icon: icon,
      ),
      DockWeight.accent => IconButton.filled(onPressed: onPressed, icon: icon),
    });
  }
}
