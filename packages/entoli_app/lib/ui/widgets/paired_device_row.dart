import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/devices/paired_devices.dart" show PairedDeviceGroups;
import "../../core/l10n/translation.dart";
import "../../data/sync/peers.dart" show PeerState, PeerStatus;
import "../../providers.dart";
import "peer_status.dart";
import "search_field.dart" show ListHeading;

/// [groups] as rows, those iCloud Sync keeps last under a heading of their
/// own. "iCloud" is a name, so it is not translated.
List<Widget> pairedDeviceRows(
  PairedDeviceGroups groups,
  Widget Function(PeerState device, {required bool kept}) row,
) => [
  for (final device in groups.byHand) row(device, kept: false),
  if (groups.iCloud.isNotEmpty) ...[
    const ListHeading("iCloud"),
    for (final device in groups.iCloud) row(device, kept: true),
  ],
];

/// A paired device: how it is reached, as a dot, its name and the button that
/// connects it, over why the last try failed. [actions] follow the button.
class PairedDeviceRow extends StatelessWidget {
  const PairedDeviceRow(
    this.device, {
    super.key,
    this.onTap,
    this.actions = const [],
  });

  final PeerState device;
  final VoidCallback? onTap;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final status = device.status;
    final color = status.color(context);
    final note = status == PeerStatus.connecting
        ? status.word.said(context.tr)
        : device.error;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  status.icon,
                  size: 16,
                  color: color,
                  semanticLabel: status.word.said(context.tr),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(device.name)),
                PeerConnectButton(device.deviceId, status: status),
                ...actions,
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(left: 24, right: 8),
                child: SelectableText(
                  note,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: color),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Connects a paired device, calls off an attempt to, or disconnects one that
/// is connected.
class PeerConnectButton extends ConsumerWidget {
  const PeerConnectButton(this.deviceId, {super.key, required this.status});

  final String deviceId;
  final PeerStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final hub = ref.watch(syncHubProvider);
    final (label, act) = switch (status) {
      PeerStatus.online => (tr.devices.disconnect, hub.disconnect),
      PeerStatus.connecting => (tr.common.cancel, hub.disconnect),
      PeerStatus.offline ||
      PeerStatus.disconnected ||
      PeerStatus.error => (tr.devices.connect, hub.connect),
    };
    return TextButton(
      onPressed: () => catchAndSay(context, () => act(deviceId)),
      child: Text(label),
    );
  }
}
