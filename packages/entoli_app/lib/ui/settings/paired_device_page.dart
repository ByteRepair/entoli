import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/date_words.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/view/fonts.dart" show monoFamily;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../core/l10n/translation.dart";
import "../../data/sync/sync_hub.dart";
import "../../providers.dart";
import "../widgets/opener_row.dart";
import "../widgets/paired_device_row.dart";
import "../widgets/peer_status.dart";
import "../widgets/section_header.dart";
import "settings_category.dart";
import "settings_sync_choice.dart";

/// This page's verbatim values render in the bundled mono, not the platform
/// alias the rest of the sync screens spell.
const _monoStyle = TextStyle(fontFamily: monoFamily, fontSize: 13);

class PairedDevicePage extends ConsumerStatefulWidget {
  const PairedDevicePage({super.key, required this.deviceId});

  final String deviceId;

  @override
  ConsumerState<PairedDevicePage> createState() => _PairedDevicePageState();
}

class _PairedDevicePageState extends ConsumerState<PairedDevicePage> {
  /// Read once: a rename travels through [PeerState], and the rest only
  /// changes at a reconnect.
  PairedDevice? _device;
  bool _loaded = false;
  String? _readError;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final device = await ref
          .read(syncHubProvider)
          .registry
          .byId(widget.deviceId);
      if (mounted) {
        setState(() {
          _device = device;
          _readError = null;
          _loaded = true;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _readError = "$error";
          _loaded = true;
        });
      }
    }
  }

  Future<void> _rename(String current) async {
    final next = await promptForText(
      context,
      title: context.tr.devices.renameCurrent(current: current),
      initial: current,
      confirmLabel: context.tr.common.rename,
    );
    if (!mounted || next == null || next == current) return;
    try {
      await ref.read(syncHubProvider).rename(widget.deviceId, next);
    } catch (error) {
      // A failed registry write must be said: an unawaited failure under a
      // button does nothing on screen.
      if (mounted) say(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = ref.watch(syncHubProvider);
    // Only this device's state: another device's dial should not rebuild
    // the page.
    final peer = ref.watch(
      syncPeersProvider.select((peers) => peers[widget.deviceId]),
    );
    final device = _device;
    final theme = Theme.of(context);
    // A dial that ends marks the device seen, the one change worth
    // re-reading.
    ref.listen(
      syncPeersProvider.select((peers) => peers[widget.deviceId]?.status),
      (_, status) {
        if (status != PeerStatus.connecting) _reload();
      },
    );

    // The header stays a category: the name sits one line down and would
    // show twice on a screen this short.
    return Scaffold(
      appBar: PageBar(title: context.tr.devices.pairedDevice),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : device == null
          // Revoked while the page was open, or the read failed: the two
          // cases must say different things.
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SelectableText(
                  _readError != null
                      ? context.tr.devices.theRecordCouldNotBe(
                          error: _readError!,
                        )
                      : context.tr.devices.noLongerPaired,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: _content(hub, device, peer, theme),
            ),
    );
  }

  // The closures below cross async gaps, so `mounted` guards this class's
  // context.
  List<Widget> _content(
    SyncHub hub,
    PairedDevice device,
    PeerState? peer,
    ThemeData theme,
  ) {
    final name = peer?.name ?? device.name;
    final status =
        peer?.status ?? PeerStatus.offline; // published at every startup.
    final peerFingerprint = device.fingerprint;
    final cloudKeeps = ref.watch(cloudKeepsProvider(widget.deviceId)).value;
    return [
      // The name as this device files it: a rename here does not rename the
      // peer, since names are each side's own.
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(
          children: [
            Expanded(child: Text(name, style: theme.textTheme.titleLarge)),
            if (cloudKeeps == false)
              TextButton.icon(
                onPressed: () => _rename(name),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(context.tr.common.rename),
              ),
          ],
        ),
      ),
      ListTile(
        leading: Icon(status.icon, size: 20, color: status.color(context)),
        title: Text(status.word.said(context.tr)),
        subtitle: peer?.error == null ? null : SelectableText(peer!.error!),
        trailing: PeerConnectButton(widget.deviceId, status: status),
      ),
      ListTile(
        title: Text(context.tr.devices.lastConnected),
        subtitle: Text(
          describeFire(device.lastSeenAt, DateTime.now(), context.tr),
        ),
      ),
      if (device.addresses.isNotEmpty)
        ListTile(
          title: Text(context.tr.devices.lastAddresses),
          subtitle: Text(device.addresses.join("\n"), style: _monoStyle),
        ),
      ListTile(
        title: Text(context.tr.devices.paired),
        subtitle: Text(
          describeFire(device.addedAt, DateTime.now(), context.tr),
        ),
      ),
      // The pair's app settings are shared, and so writable, only where it
      // chose to sync them.
      ValueListenableBuilder(
        valueListenable: hub.settingsSync.precedences,
        builder: (context, precedences, _) {
          final syncs = precedences[widget.deviceId]?.syncs ?? false;
          return OpenerRow(
            icon: Icons.tune,
            title: context.tr.common.settings,
            subtitle: syncs
                ? context.tr.devices.settingsOf(name: name)
                : context.tr.devices.settingsNeedSync(name: name),
            onTap: syncs
                ? () => openPairedDeviceSettings(
                    context,
                    deviceId: widget.deviceId,
                    name: name,
                  )
                : null,
          );
        },
      ),
      const Divider(),
      SectionHeader(
        context.tr.devices.profileAndProviders,
        description: settingsSyncExplained.said(context.tr),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SettingsSyncChoice(deviceId: widget.deviceId, peerName: name),
      ),
      const Divider(),
      SectionHeader(
        context.tr.devices.deviceFingerprint,
        description: context.tr.devices.theCodeOverNameS(name: name),
      ),
      if (peerFingerprint case final fingerprint?)
        _FingerprintLine(fingerprint)
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(context.tr.devices.theStoredKeyIsNot),
        ),
      const Divider(),
      SectionHeader(context.tr.devices.thisDevice),
      _FingerprintLine(hub.identity.fingerprint),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: mutedParagraph(
          context,
          context.tr.devices.aFingerprintIsACode(name: name),
        ),
      ),
      const Divider(),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: switch (cloudKeeps) {
          null => null,
          true => mutedParagraph(
            context,
            context.tr.devices.pairedByIcloudSync,
          ),
          false => Center(
            child: TextButton.icon(
              onPressed: () async {
                final ok = await confirmRevokeDevice(
                  context,
                  name,
                  () => hub.revoke(widget.deviceId),
                );
                if (ok && mounted) Navigator.of(context).pop();
              },
              icon: const Icon(Icons.link_off),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              label: Text(context.tr.devices.revoke),
            ),
          ),
        },
      ),
    ];
  }
}

/// Revoking asks first, from the row and the device's page alike, so the two
/// wordings cannot drift apart. False leaves both surfaces as they were.
Future<bool> confirmRevokeDevice(
  BuildContext context,
  String name,
  Future<void> Function() revoke,
) async {
  final ok = await confirm(
    context,
    title: context.tr.devices.revokeDevice,
    message: context.tr.devices.unpairFromNameTheyWill(name: name),
    confirmLabel: context.tr.devices.revoke,
    destructive: true,
  );
  if (!ok) return false;
  try {
    await revoke();
  } catch (error) {
    if (context.mounted) say(context, error);
    return false;
  }
  return true;
}

/// One shape for both fingerprints, so neither looks like more.
class _FingerprintLine extends StatelessWidget {
  const _FingerprintLine(this.value);

  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(
            Icons.fingerprint_outlined,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(value, style: _monoStyle)),
          IconButton(
            tooltip: context.tr.devices.copyFingerprint,
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: () => copyToClipboard(
              context,
              value,
              said: context.tr.devices.fingerprintCopied,
            ),
          ),
        ],
      ),
    );
  }
}
