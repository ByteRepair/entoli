import "package:flutter/material.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/action_icon.dart";

import "../../../core/l10n/translation.dart";

/// What the user has said that no turn has yet, above the composer: what the
/// running turn reads at its next step, then what waits for a turn after it,
/// in the order it will be said. Framed as the task strip is, its header
/// opening and closing the whole of it. Each row can move to the other group,
/// be taken back into the composer, or be removed.
class WaitingTray extends StatefulWidget {
  const WaitingTray({
    super.key,
    required this.steering,
    required this.queued,
    required this.onQueue,
    required this.onSteer,
    required this.canSteer,
    required this.onWithdraw,
    required this.onRemove,
  });

  final List<Message> steering;
  final List<Message> queued;

  /// A steering say, sent after the turn instead.
  final ValueChanged<String> onQueue;

  /// A queued say, said into the running turn instead.
  final ValueChanged<String> onSteer;

  /// Whether a queued say would reach a running turn, which is where it can
  /// be sent now.
  final bool Function(Message say) canSteer;

  final ValueChanged<String> onWithdraw;
  final ValueChanged<String> onRemove;

  @override
  State<WaitingTray> createState() => _WaitingTrayState();
}

class _WaitingTrayState extends State<WaitingTray> {
  var _open = true;

  @override
  Widget build(BuildContext context) {
    final groups = _Group.of(widget, context);
    if (groups.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            groups: groups,
            open: _open,
            onTap: () => setState(() => _open = !_open),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final group in groups) ...group.build(context)],
              ),
            ),
        ],
      ),
    );
  }
}

/// One kind of waiting say: its icon, its label, and the button that moves a
/// say to the other kind.
class _Group {
  const _Group({
    required this.says,
    required this.icon,
    required this.label,
    required this.moveIcon,
    required this.moveTooltip,
    required this.onMove,
    required this.canMove,
    required this.tray,
  });

  final List<Message> says;
  final IconData icon;
  final String label;
  final IconData moveIcon;
  final String moveTooltip;
  final ValueChanged<String> onMove;

  /// Whether a say of this kind can move to the other now.
  final bool Function(Message say) canMove;
  final WaitingTray tray;

  /// The groups [tray] has something in, steers first.
  static List<_Group> of(WaitingTray tray, BuildContext context) {
    final tr = context.tr.chat;
    return [
      _Group(
        says: tray.steering,
        icon: Icons.subdirectory_arrow_right,
        label: tr.atTheNextStep,
        moveIcon: Icons.schedule_send,
        moveTooltip: tr.sendAfterThisTurnInstead,
        onMove: tray.onQueue,
        canMove: (_) => true,
        tray: tray,
      ),
      _Group(
        says: tray.queued,
        icon: Icons.schedule,
        label: tr.afterThisTurn,
        moveIcon: Icons.send,
        moveTooltip: tr.sendNowInstead,
        onMove: tray.onSteer,
        canMove: tray.canSteer,
        tray: tray,
      ),
    ].where((g) => g.says.isNotEmpty).toList();
  }

  /// Its label, then a row for each say.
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

/// The tray's top row: its title, how many of each kind wait, and whether it
/// is open.
class _Header extends StatelessWidget {
  const _Header({
    required this.groups,
    required this.open,
    required this.onTap,
  });

  final List<_Group> groups;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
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
            Icon(open ? Icons.expand_more : Icons.expand_less, size: 18),
          ],
        ),
      ),
    );
  }
}

/// One waiting say, on one line, with what can be done with it.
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
        if (group.canMove(say))
          ActionIcon(
            icon: group.moveIcon,
            tooltip: group.moveTooltip,
            onPressed: () => group.onMove(say.id),
          ),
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
    );
  }
}
