import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/anchored_menu.dart";
import "package:entoli_core/view/widgets/unfold.dart";

import "../../../app/devices/device.dart";
import "../../../app/new_chat_session.dart";
import "../../../app/project_groups.dart";
import "../../../core/l10n/translation.dart";
import "../../../providers.dart";

/// Where the next chat is made, where the shown project is on another device
/// too: the combined project view folds those copies into one badge, which
/// cannot say which is meant. The choice is the screen session's rather than
/// the sidebar's, since combined view holds the selection to the group's home.
/// Shown only where another device is up to make the chat on.
class NewChatDevicePicker extends ConsumerWidget {
  const NewChatDevicePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(appSettingsProvider.select((s) => s.combinedProjectView))) {
      return const SizedBox.shrink();
    }
    return Unfold(
      open: ref.watch(shownElsewhereUpProvider),
      builder: (context) => _choice(context, ref),
    );
  }

  Widget _choice(BuildContext context, WidgetRef ref) {
    final group = ref.watch(shownProjectProvider);
    final places = group.places;
    final alone = places.length == 1;
    final session = ref.watch(newChatSessionProvider);
    // `Unfold`'s row spans the width and aligns its child top-left; centered
    // here, the picker sits under the middle of the project chips.
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ValueListenableBuilder(
          valueListenable: session.place,
          // A project only a paired device has says whose it is and offers
          // nothing to pick; where there are places beside this one it stays a
          // chip, even with one of them away, so an online one is still in
          // reach.
          // The device watched is the place's, so it is watched by a consumer
          // of its own: the picker's subscriptions then follow the place
          // rather than outliving it.
          builder: (context, place, _) => Consumer(
            builder: (context, ref, _) => _DeviceChoice(
              label: _where(context, ref, place),
              tooltip: context.tr.chat.chooseTheDeviceForThisChat,
              onTap: alone ? null : () => _choose(context, ref, places, place),
            ),
          ),
        ),
      ),
    );
  }

  /// What the chip says of [at]: "On this device", "On Desktop", or "On
  /// Desktop · offline" while that device is away.
  String _where(BuildContext context, WidgetRef ref, ProjectRef at) {
    if (at.device == null) return context.tr.chat.onThisDevice;
    final device = ref.watch(deviceProvider(at.device));
    final name = _deviceName(context, ref.watch(device.name));
    return ref.watch(device.online)
        ? context.tr.chat.onDevice(device: name)
        : context.tr.chat.onDeviceOffline(device: name);
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    List<ProjectRef> places,
    ProjectRef selected,
  ) async {
    PopupMenuEntry<ProjectRef> item(ProjectRef at) {
      final device = ref.read(deviceProvider(at.device));
      final online = ref.read(device.online);
      final name = _deviceName(context, ref.read(device.name));
      return CheckedPopupMenuItem<ProjectRef>(
        value: at,
        checked: at == selected,
        enabled: online,
        child: Text(
          online ? name : context.tr.chat.deviceOffline(device: name),
        ),
      );
    }

    final picked = await showAnchoredMenu<ProjectRef>(context, [
      for (final at in places) item(at),
    ]);
    if (picked == null || !context.mounted) return;
    ref.read(newChatSessionProvider).pick(picked);
  }
}

String _deviceName(BuildContext context, String? name) =>
    name ?? context.tr.devices.thisDevice;

/// A chip when [onTap] says the device can be changed, a quiet label where
/// there is nothing to pick.
class _DeviceChoice extends StatelessWidget {
  const _DeviceChoice({required this.label, this.tooltip, this.onTap});

  final String label;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (onTap == null) {
      return Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return ActionChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.devices_other,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(label),
          const Icon(Icons.arrow_drop_down, size: 18),
        ],
      ),
      tooltip: tooltip,
      onPressed: onTap,
    );
  }
}
