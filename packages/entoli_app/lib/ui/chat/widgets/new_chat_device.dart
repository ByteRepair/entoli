import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/anchored_menu.dart";

import "../../../app/devices/project.dart";
import "../../../app/new_chat_session.dart";
import "../../../app/project_groups.dart";
import "../../../core/l10n/translation.dart";
import "../../../providers.dart";

/// Where the next chat is made, where the shown project is on another device
/// too: the combined project view folds those copies into one badge, which
/// cannot say which is meant. The choice is the screen session's rather than
/// the sidebar's, since combined view holds the selection to the group's home.
class NewChatDevicePicker extends ConsumerWidget {
  const NewChatDevicePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(appSettingsProvider.select((s) => s.combinedProjectView))) {
      return const SizedBox.shrink();
    }
    final group = ref.watch(shownProjectProvider);
    final places = group.places;
    final alone = places.length == 1;
    if (alone && group.home.device == null) return const SizedBox.shrink();
    final session = ref.watch(newChatSessionProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ValueListenableBuilder(
        valueListenable: session.place,
        builder: (context, place, _) {
          final project = ref.watch(projectProvider(place));
          final name = ref.watch(project.device.name);
          final online = ref.watch(project.device.online);
          final label = switch ((place.device, online)) {
            (null, _) => context.tr.chat.onThisDevice,
            (_, true) => context.tr.chat.onDevice(
              device: _deviceName(context, name),
            ),
            (_, false) => context.tr.chat.onDeviceOffline(
              device: _deviceName(context, name),
            ),
          };
          // A project only a paired device has says whose it is and offers
          // nothing to pick; where there are places beside this one it stays
          // a chip, even with the placed device away, so an online one is
          // still in reach.
          return Builder(
            builder: (context) => _DeviceChoice(
              label: label,
              tooltip: alone
                  ? null
                  : context.tr.chat.chooseTheDeviceForThisChat,
              onTap: alone ? null : () => _choose(context, ref, places, place),
            ),
          );
        },
      ),
    );
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    List<ProjectRef> places,
    ProjectRef selected,
  ) async {
    PopupMenuEntry<ProjectRef> item(ProjectRef at) {
      final project = ref.read(projectProvider(at));
      final online = ref.read(project.device.online);
      final name = _deviceName(context, ref.read(project.device.name));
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
