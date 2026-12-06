import "package:flutter/material.dart";
import "package:entoli_core/view/widgets/notice.dart";

/// What a reset puts a value back on, and the words for it: the tooltip
/// before, the notice after.
sealed class ResetTarget {
  const ResetTarget();

  /// The button's tooltip.
  String get tooltip;

  /// The notice once done, about the setting called [title].
  String said(String? title);
}

/// The built-in default, at the top level for a setting.
final class TheDefault extends ResetTarget {
  const TheDefault([this.value]);

  /// How the default reads, "on" or "20"; null where it has no short name.
  final String? value;

  String get _named => value == null ? "the default" : "the default ($value)";

  @override
  String get tooltip => "Reset to $_named";

  @override
  String said(String? title) => "${title ?? "It"} is back to $_named.";
}

/// Whatever the level above answers, which the value then follows.
final class TheLevelAbove extends ResetTarget {
  const TheLevelAbove(this.owner, [this.value]);

  /// Whose setting it follows: "the app's", "the project's".
  final String owner;

  /// What that level answers now.
  final String? value;

  String get _named =>
      value == null ? "$owner setting" : "$owner setting ($value)";

  @override
  String get tooltip => "Use $_named";

  @override
  String said(String? title) => "${title ?? "It"} follows $_named again.";
}

/// A target only its caller can name: a provider's default model, a
/// default question.
final class NamedTarget extends ResetTarget {
  const NamedTarget(this.label);

  final String label;

  @override
  String get tooltip => "Reset to $label";

  @override
  String said(String? title) => "${title ?? "It"} is back to $label.";
}

/// A control's reset: what it restores, the write that does, and the write
/// that takes it back. A control holding nothing to reset is handed none.
final class Reset {
  const Reset({required this.to, required this.restore, this.undo, this.title});

  final ResetTarget to;
  final VoidCallback restore;

  /// Puts back what was held; null where that cannot be done.
  final VoidCallback? undo;

  /// The setting's name, for the notice.
  final String? title;

  /// Restores, and says so with an Undo.
  void run(BuildContext context) {
    restore();
    ResetListener._of(context)?.call(this);
    final undo = this.undo;
    notify(
      context,
      to.said(title),
      action: undo == null ? null : (label: "Undo", onPressed: undo),
    );
  }
}

/// Told of each reset run below it: an advanced row, whose own notice
/// replaces the reset's when the row hides, keeps the Undo through it.
class ResetListener extends InheritedWidget {
  const ResetListener({super.key, required this.onReset, required super.child});

  final ValueChanged<Reset> onReset;

  static ValueChanged<Reset>? _of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ResetListener>()?.onReset;

  @override
  bool updateShouldNotify(ResetListener oldWidget) => false;
}

/// The reset button. With no [reset] its slot stays, empty, so the row does
/// not shift as a value comes and goes.
class ResetButton extends StatelessWidget {
  const ResetButton(this.reset, {super.key});

  final Reset? reset;

  @override
  Widget build(BuildContext context) {
    final reset = this.reset;
    final button = IconButton(
      icon: const Icon(Icons.settings_backup_restore),
      // Its own colour, so a disabled row around it does not grey a reset
      // that still works.
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      tooltip: reset?.to.tooltip,
      onPressed: reset == null ? null : () => reset.run(context),
    );
    return reset == null
        ? Visibility.maintain(visible: false, child: button)
        : button;
  }
}
