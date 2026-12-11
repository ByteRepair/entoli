import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/translation.dart";
import "../../data/sync/peers.dart" show PeerStatus;

/// How a connection reads on screen, wherever it is said: one home, so no two
/// places drift.
extension PeerStatusLook on PeerStatus {
  IconData get icon => switch (this) {
    PeerStatus.online => Icons.circle,
    PeerStatus.connecting ||
    PeerStatus.offline ||
    PeerStatus.disconnected => Icons.circle_outlined,
    PeerStatus.error => Icons.error_outline,
  };

  Color color(ThemeData theme) => switch (this) {
    PeerStatus.online => Colors.green,
    PeerStatus.connecting => theme.colorScheme.primary,
    PeerStatus.offline ||
    PeerStatus.disconnected => theme.colorScheme.onSurfaceVariant,
    PeerStatus.error => theme.colorScheme.error,
  };

  Phrase get word => switch (this) {
    PeerStatus.online => Phrase((tr) => tr.models.connected),
    PeerStatus.connecting => Phrase((tr) => tr.devices.connecting),
    PeerStatus.offline ||
    PeerStatus.error => Phrase((tr) => tr.devices.notConnected),
    PeerStatus.disconnected => Phrase((tr) => tr.devices.disconnected),
  };
}
