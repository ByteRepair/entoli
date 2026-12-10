import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/notice.dart";

import "../../core/l10n/translation.dart";

/// What a reset puts a value back on, and the words for it: the tooltip
/// before, the notice after. A value it names is shown as it is, so a caller
/// translates it.
sealed class ResetTarget {
  const ResetTarget();

  /// The button's tooltip.
  String tooltip(Translations tr);

  /// The notice once done, about the setting called [title].
  String said(Translations tr, String? title);
}

/// The built-in default, at the top level for a setting.
final class TheDefault extends ResetTarget {
  const TheDefault([this.value]);

  /// How the default reads, "on" or "20"; null where it has no short name.
  final String? value;

  @override
  String tooltip(Translations tr) => switch (value) {
    null => tr.settings.resetToTheDefault,
    final value => tr.settings.resetToTheDefaultValue(value: value),
  };

  @override
  String said(Translations tr, String? title) {
    title ??= tr.settings.it;
    return switch (value) {
      null => tr.settings.titleIsBackToTheDefault(title: title),
      final value => tr.settings.titleIsBackToTheDefaultValue(
        title: title,
        value: value,
      ),
    };
  }
}

/// Whose setting a level follows where it holds none of its own.
enum Owner {
  app,
  defaultProject,
  project,
  chat;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      Owner.app => tr.settings.theApps,
      Owner.defaultProject => tr.settings.theDefaultProjects,
      Owner.project => tr.settings.theProjects,
      Owner.chat => tr.settings.theChats,
    },
  );
}

/// Whatever the level above answers, which the value then follows.
final class TheLevelAbove extends ResetTarget {
  const TheLevelAbove(this.owner, [this.value]);

  final Owner owner;

  /// What that level answers now.
  final String? value;

  @override
  String tooltip(Translations tr) {
    final owner = this.owner.label.said(tr);
    return switch (value) {
      null => tr.settings.useOwnerSetting(owner: owner),
      final value => tr.settings.useOwnerSettingValue(
        owner: owner,
        value: value,
      ),
    };
  }

  @override
  String said(Translations tr, String? title) {
    title ??= tr.settings.it;
    final owner = this.owner.label.said(tr);
    return switch (value) {
      null => tr.settings.titleFollowsOwnerSettingAgain(
        title: title,
        owner: owner,
      ),
      final value => tr.settings.titleFollowsOwnerSettingValue(
        title: title,
        owner: owner,
        value: value,
      ),
    };
  }
}

/// A target only its caller can name: a provider's default model, a
/// default question.
final class NamedTarget extends ResetTarget {
  const NamedTarget(this.label);

  /// Already translated where it is a phrase.
  final String label;

  @override
  String tooltip(Translations tr) => tr.settings.resetToName(label: label);

  @override
  String said(Translations tr, String? title) => tr.settings.titleIsBackToName(
    label: label,
    title: title ?? tr.settings.it,
  );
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
      to.said(context.tr, title),
      action: undo == null
          ? null
          : (label: context.tr.common.undo, onPressed: undo),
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
      tooltip: reset?.to.tooltip(context.tr),
      onPressed: reset == null ? null : () => reset.run(context),
    );
    return reset == null
        ? Visibility.maintain(visible: false, child: button)
        : button;
  }
}
