import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../app/devices/device.dart" show Access;
import "../../../core/l10n/translation.dart";
import "../../../data/sync/sync_hub.dart" show CopyProgress, TransferDirection;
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
  MirrorStrip.remote({super.key, required String deviceName})
    : _icon = Icons.devices_other,
      _tone = _Tone.there,
      _text = Phrase((tr) => tr.chat.onDevice(device: deviceName));

  /// The same, with a copy kept here for when it goes.
  MirrorStrip.kept({super.key, required String deviceName})
    : _icon = Icons.sync,
      _tone = _Tone.there,
      _text = Phrase((tr) => tr.chat.onDeviceKept(device: deviceName));

  /// The home device has gone. Nothing here is moving any more.
  MirrorStrip.offline({super.key, required String deviceName})
    : _icon = Icons.wifi_off_outlined,
      _tone = _Tone.gone,
      _text = Phrase((tr) => tr.chat.deviceIsOffline(device: deviceName));

  /// The home device is away, and the copy kept here is the chat meanwhile.
  MirrorStrip.copy({super.key, required String deviceName})
    : _icon = Icons.sync,
      _tone = _Tone.here,
      _text = Phrase((tr) => tr.chat.offlineCopyOfDevice(device: deviceName));

  /// The copy's files are on their way here, or back.
  MirrorStrip.syncing(CopyProgress progress, {super.key})
    : _icon = Icons.sync,
      _tone = _Tone.here,
      _text = Phrase(
        (tr) => switch (progress.direction) {
          TransferDirection.download => tr.chat.syncingDownload(
            percent: progress.percent,
          ),
          TransferDirection.upload => tr.chat.syncingUpload(
            percent: progress.percent,
          ),
        },
      );

  final IconData _icon;
  final _Tone _tone;
  final Phrase _text;

  @override
  Widget build(BuildContext context) {
    final (under, on) = _tone.colors(Theme.of(context).colorScheme);
    return Material(
      color: under,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(_icon, size: 16, color: on),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _text.said(context.tr),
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

/// Where a strip says its chat is.
enum _Tone {
  there,
  here,
  gone;

  /// Under the strip, and on it.
  (Color, Color) colors(ColorScheme scheme) => switch (this) {
    there => (scheme.primaryContainer, scheme.onPrimaryContainer),
    here => (scheme.secondaryContainer, scheme.onSecondaryContainer),
    gone => (scheme.errorContainer, scheme.onErrorContainer),
  };
}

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
  final Access access;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tr = context.tr.chat;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        switch (access) {
          Access.full => lives,
          // What is changed here meanwhile reaches it later.
          Access.sharedOnly => tr.deviceGetsYourChanges(device: deviceName),
          Access.readOnly => tr.deviceIsOfflineTheseSettings(
            device: deviceName,
          ),
        },
        style: theme.textTheme.bodySmall?.copyWith(
          color: access == Access.readOnly
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
