import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/l10n/translation.dart";
import "../../../data/sync/peers.dart" show PeerStatus;
import "../../../providers.dart";
import "../../settings/settings_category.dart";
import "../../widgets/peer_status.dart";

/// How the paired devices are reached, as the nearest to connected of them
/// is; null with none paired.
final _statusProvider = Provider<PeerStatus?>((ref) {
  final statuses = {
    for (final peer in ref.watch(syncPeersProvider).values) peer.status,
  };
  if (statuses.isEmpty) return null;
  return const [
    PeerStatus.online,
    PeerStatus.connecting,
  ].firstWhere(statuses.contains, orElse: () => PeerStatus.offline);
});

/// Whether any paired device is connected, as a dot on the way to Settings >
/// Sync. Nothing where none is paired.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(_statusProvider);
    if (status == null) return const SizedBox.shrink();
    final tr = context.tr;
    return IconButton(
      icon: Badge(
        backgroundColor: Colors.transparent,
        padding: EdgeInsets.zero,
        label: Icon(
          status.icon,
          size: 10,
          color: status.color(Theme.of(context)),
        ),
        child: const Icon(Icons.devices_outlined),
      ),
      tooltip: "${tr.settings.sync} · ${status.word.said(tr)}",
      onPressed: () => openSettings(context, category: SettingsCategory.sync),
    );
  }
}
