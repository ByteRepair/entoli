import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../app/devices/device.dart" show SettingsAccess;
import "../../../core/l10n/translation.dart";
import "stand_in_bar.dart";

/// What sits where the composer does while a paired device is away: why
/// there is nothing to type into, over a snapshot that has stopped moving.
class ViewOnlyBar extends StatelessWidget {
  const ViewOnlyBar({super.key});

  @override
  Widget build(BuildContext context) => StandInBar(
    icon: Icons.cloud_off_outlined,
    text: context.tr.chat.offlineShowingWhatThisDevice,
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
        context.tr.chat.onDevice(device: deviceName),
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      _Standing.offline => (
        Icons.wifi_off_outlined,
        context.tr.chat.deviceIsOffline(device: deviceName),
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      _Standing.copy => (
        Icons.offline_pin_outlined,
        context.tr.chat.offlineCopyOfDevice(device: deviceName),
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
    required this.lives,
    required this.deviceName,
    required this.access,
  });

  /// What says it lives there: "This chat lives on Laptop."
  final String lives;
  final String deviceName;
  final SettingsAccess access;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tr = context.tr.chat;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        switch (access) {
          SettingsAccess.full => lives,
          // What is changed here meanwhile reaches it later.
          SettingsAccess.sharedOnly => tr.deviceGetsYourChanges(
            device: deviceName,
          ),
          SettingsAccess.readOnly => tr.deviceIsOfflineTheseSettings(
            device: deviceName,
          ),
        },
        style: theme.textTheme.bodySmall?.copyWith(
          color: access == SettingsAccess.readOnly
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
