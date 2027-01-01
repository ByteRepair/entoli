import "dart:math" as math;

import "package:flutter/material.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/action_icon.dart";

import "../../../core/l10n/translation.dart";
import "strip_frame.dart";

/// What the user has said that no turn has yet, above the composer: what the
/// running turn reads at its next step, then what waits for a turn after it.
class WaitingTray extends StatelessWidget {
  const WaitingTray({
    super.key,
    required this.steering,
    required this.queued,
    required this.open,
    required this.onToggle,
    required this.onQueue,
    required this.onSteer,
    required this.onSteerNow,
    required this.canSteer,
    required this.canSteerNow,
    required this.canEdit,
    required this.onWithdraw,
    required this.onRemove,
  });

  final List<Message> steering;
  final List<Message> queued;

  /// Whether its body is unfolded. [TurnSurface] keeps at most one strip open.
  final bool open;
  final VoidCallback onToggle;

  /// A steering say, sent after the turn instead.
  final ValueChanged<String> onQueue;

  /// A queued say, said into the running turn instead.
  final ValueChanged<String> onSteer;

  /// A steering say read now rather than at the next step boundary.
  final ValueChanged<String> onSteerNow;

  /// Whether a queued say would reach a running turn, which is where it can
  /// be sent now.
  final bool Function(Message say) canSteer;

  /// Whether a steering say may be read now: not while the turn waits on the
  /// user for an answer.
  final bool Function(Message say) canSteerNow;

  /// Whether a say can be moved, taken back or removed here: a mirror's are
  /// the home device's.
  final bool canEdit;

  final ValueChanged<String> onWithdraw;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final groups = _Group.of(this, context);
    if (groups.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return StripFrame(
      open: open,
      onToggle: onToggle,
      rowHeight: math.max(
        _actionHeight(theme),
        stripLineHeight(context, theme.textTheme.bodyMedium),
      ),
      chevronLabel: open
          ? context.tr.chat.hideWhatIsWaiting
          : context.tr.chat.showWhatIsWaiting,
      header: [
        Expanded(
          child: Text(
            context.tr.chat.waitingToSend,
            style: theme.textTheme.bodyMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        for (final group in groups) ...[
          const SizedBox(width: 16),
          Icon(group.icon, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Text("${group.says.length}", style: theme.textTheme.bodyMedium),
        ],
        const SizedBox(width: 16),
      ],
      bodyPadding: const EdgeInsets.only(left: 12, bottom: 2),
      body: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final group in groups) ...group.build(context)],
      ),
    );
  }
}

/// The height an [ActionIcon] comes out at in a row: its own height, trimmed
/// by the compact density, and floored by the platform's tap target.
double _actionHeight(ThemeData theme) {
  final target = theme.materialTapTargetSize == MaterialTapTargetSize.padded
      ? kMinInteractiveDimension
      : 0.0;
  return math.max(ActionIcon.height, target) +
      VisualDensity.compact.baseSizeAdjustment.dy;
}

/// One thing a row offers beside taking the say back or removing it.
class _RowAction {
  const _RowAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.offered = _always,
    this.now = false,
  });

  final IconData icon;
  final String tooltip;
  final ValueChanged<String> onPressed;

  /// Whether it is on offer on a mirror too, being the home device's to do.
  final bool now;

  /// Whether it is on offer for a say, which some are only while the turn can
  /// take it.
  final bool Function(Message say) offered;

  static bool _always(Message _) => true;
}

class _Group {
  const _Group({
    required this.says,
    required this.icon,
    required this.label,
    required this.actions,
    required this.tray,
  });

  final List<Message> says;
  final IconData icon;
  final String label;
  final List<_RowAction> actions;
  final WaitingTray tray;

  /// The groups [tray] has something in, steers first: what the running turn
  /// reads at its next step, then what waits for a turn after it.
  static List<_Group> of(WaitingTray tray, BuildContext context) {
    final tr = context.tr.chat;
    return [
      _Group(
        says: tray.steering,
        icon: Icons.subdirectory_arrow_right,
        label: tr.atTheNextStep,
        actions: [
          _RowAction(
            icon: Icons.arrow_upward,
            tooltip: tr.sendNow,
            onPressed: tray.onSteerNow,
            offered: tray.canSteerNow,
            now: true,
          ),
          _RowAction(
            icon: Icons.schedule_send,
            tooltip: tr.sendAfterThisTurnInstead,
            onPressed: tray.onQueue,
          ),
        ],
        tray: tray,
      ),
      _Group(
        says: tray.queued,
        icon: Icons.schedule,
        label: tr.afterThisTurn,
        actions: [
          _RowAction(
            icon: Icons.subdirectory_arrow_right,
            tooltip: tr.sendAtNextStep,
            onPressed: tray.onSteer,
            offered: tray.canSteer,
          ),
        ],
        tray: tray,
      ),
    ].where((g) => g.says.isNotEmpty).toList();
  }

  List<Widget> build(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      for (final say in says) _Row(say, group: this),
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row(this.say, {required this.group});

  final Message say;
  final _Group group;

  static final _space = RegExp(r"\s+");

  /// [say] on one line, or the files it carries where it said nothing.
  static String line(Message say) {
    final text = say.plainText.trim().replaceAll(_space, " ");
    if (text.isNotEmpty) return text;
    return say.files.map((f) => f.filename).join(", ");
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tray = group.tray;
    return Row(
      children: [
        Icon(group.icon, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            line(say),
            style: theme.textTheme.bodyMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        for (final action in group.actions)
          if (action.offered(say) && (tray.canEdit || action.now))
            ActionIcon(
              icon: action.icon,
              tooltip: action.tooltip,
              onPressed: () => action.onPressed(say.id),
            ),
        if (tray.canEdit) ...[
          ActionIcon(
            icon: Icons.undo,
            tooltip: context.tr.chat.takeBack,
            onPressed: () => tray.onWithdraw(say.id),
          ),
          ActionIcon(
            icon: Icons.close,
            tooltip: context.tr.common.remove,
            onPressed: () => tray.onRemove(say.id),
          ),
        ],
      ],
    );
  }
}
