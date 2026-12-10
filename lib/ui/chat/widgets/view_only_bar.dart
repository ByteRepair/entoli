import "package:flutter/material.dart";

import "stand_in_bar.dart";

/// What sits where the composer does while a paired device is away: why
/// there is nothing to type into, over a snapshot that has stopped moving.
class ViewOnlyBar extends StatelessWidget {
  const ViewOnlyBar({super.key});

  @override
  Widget build(BuildContext context) => const StandInBar(
    icon: Icons.cloud_off_outlined,
    text: "Offline — showing what this device last had",
    alarming: true,
  );
}

/// The strip under the title bar of a page whose data is a paired device's —
/// a mirrored chat, its settings, a project there — and the one thing on it
/// that says so. A row of its own rather than over the content, so nothing
/// under it is hidden. Its states are the same shape, so they are one widget.
class MirrorStrip extends StatelessWidget {
  /// Read, written and run there.
  const MirrorStrip.remote({super.key, required this.deviceName})
    : _standing = _Standing.remote;

  /// The home device has gone. Nothing here is moving any more.
  const MirrorStrip.offline({super.key, required this.deviceName})
    : _standing = _Standing.offline;

  /// The home device is away, and the copy kept here is the chat meanwhile.
  const MirrorStrip.copy({super.key, required this.deviceName})
    : _standing = _Standing.copy;

  final String deviceName;
  final _Standing _standing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, text, under, on) = switch (_standing) {
      _Standing.remote => (
        Icons.devices_other,
        "On $deviceName",
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      _Standing.offline => (
        Icons.wifi_off_outlined,
        "$deviceName is offline",
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      _Standing.copy => (
        Icons.offline_pin_outlined,
        "Offline copy, syncs with $deviceName when it is back",
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
    };
    return Material(
      color: under,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 16, color: on),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: on, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Standing { remote, offline, copy }

/// A settings page's line saying whose values it shows: [deviceName]'s, and
/// while it is away, that nothing changes until it is back.
class DeviceNotice extends StatelessWidget {
  const DeviceNotice({
    super.key,
    required this.what,
    required this.deviceName,
    required this.online,
    this.kept = false,
  });

  /// What lives there: "chat", "project".
  final String what;
  final String deviceName;
  final bool online;

  /// Whether what is changed here meanwhile reaches it later.
  final bool kept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        online
            ? "This $what lives on $deviceName."
            : kept
            ? "$deviceName is offline. It gets your changes once it is back."
            : "$deviceName is offline. These settings can be changed once it "
                  "is back.",
        style: theme.textTheme.bodySmall?.copyWith(
          color: online || kept
              ? theme.colorScheme.onSurfaceVariant
              : theme.colorScheme.error,
        ),
      ),
    );
  }
}
