import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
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
import "../widgets/section_header.dart";
import "settings_sync_choice.dart";

/// The verbatim values' face: this page's fingerprints and last address
/// render in the bundled mono, not the platform alias the rest of the sync
/// screens' older literals spell.
const _monoStyle = TextStyle(fontFamily: monoFamily, fontSize: 13);

/// How a connection reads on screen. The paired-device row on the Sync page
/// and the device's own page below share the icon and the colour — one home
/// so the two cannot drift; the word is the page's alone, private for it.
IconData peerStatusIcon(PeerStatus status) => switch (status) {
  PeerStatus.online => Icons.circle,
  PeerStatus.connecting => Icons.circle_outlined,
  PeerStatus.offline || PeerStatus.disconnected => Icons.circle_outlined,
  PeerStatus.error => Icons.error_outline,
};

Color peerStatusColor(PeerStatus status, ThemeData theme) => switch (status) {
  PeerStatus.online => Colors.green,
  PeerStatus.connecting => theme.colorScheme.primary,
  PeerStatus.offline ||
  PeerStatus.disconnected => theme.colorScheme.onSurfaceVariant,
  PeerStatus.error => theme.colorScheme.error,
};

/// Connects a paired device, or disconnects one that is connected.
class PeerConnectButton extends StatelessWidget {
  const PeerConnectButton({
    super.key,
    required this.hub,
    required this.deviceId,
    required this.status,
  });

  final SyncHub hub;
  final String deviceId;
  final PeerStatus status;

  @override
  Widget build(BuildContext context) {
    final connected = SyncPeers.connected(status);
    return TextButton(
      onPressed: () => catchAndSay(
        context,
        () => connected ? hub.disconnect(deviceId) : hub.connect(deviceId),
      ),
      child: Text(
        connected ? context.tr.devices.disconnect : context.tr.devices.connect,
      ),
    );
  }
}

Phrase _peerStatusWord(PeerStatus status) => switch (status) {
  PeerStatus.online => Phrase((tr) => tr.models.connected),
  PeerStatus.connecting => Phrase((tr) => tr.devices.connecting),
  PeerStatus.offline ||
  PeerStatus.error => Phrase((tr) => tr.devices.notConnected),
  PeerStatus.disconnected => Phrase((tr) => tr.devices.disconnected),
};

/// A paired device's own page, reached by clicking its row on the Sync page:
/// the record as this device holds it — the name, the connection, when it
/// was last reached — with the rename beside it, and then the two
/// fingerprints a pair exists to compare.
class PairedDevicePage extends ConsumerStatefulWidget {
  const PairedDevicePage({super.key, required this.deviceId});

  final String deviceId;

  @override
  ConsumerState<PairedDevicePage> createState() => _PairedDevicePageState();
}

class _PairedDevicePageState extends ConsumerState<PairedDevicePage> {
  /// The record, read once. A name change travels through [PeerState] instead
  /// — the rename updates both sides — and everything else here only changes
  /// at a reconnect, where being on this page is the odd case.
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
      // A registry write that could not get through is said, not dropped:
      // an unawaited failure under a pressed button does nothing on screen.
      if (mounted) say(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = ref.watch(syncHubProvider);
    // One device's state, and only that device's: the page is rebuilt when
    // its own name, status or error moves, not when an unrelated device's
    // dial does.
    final peer = ref.watch(
      syncPeersProvider.select((peers) => peers[widget.deviceId]),
    );
    final device = _device;
    final theme = Theme.of(context);
    // The record's fresh half is what this page's own Connect writes — a
    // dial that ends marks the device seen. The one change worth re-reading
    // for, answered when the status settles rather than as a comment.
    ref.listen(
      syncPeersProvider.select((peers) => peers[widget.deviceId]?.status),
      (_, status) {
        if (status != PeerStatus.connecting) _reload();
      },
    );

    // The header stays a category ("Paired device"); the name it would have
    // repeated sits one line down, and a title saying who this is a page
    // about would show it twice on a screen this short.
    return Scaffold(
      appBar: PageBar(title: context.tr.devices.pairedDevice),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : device == null
          // Revoked (there as here) while the page was open: the record
          // went. A read that could not get through says what did not;
          // the answer would otherwise be the same false "gone".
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

  // The state's own context: the closures below cross async gaps, and a
  // context guarded by `mounted` is this class's to guard.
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
    return [
      // The name as this device files it, and the rename beside it. Nothing
      // here renames the peer itself: names are each side's own.
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(
          children: [
            Expanded(child: Text(name, style: theme.textTheme.titleLarge)),
            TextButton.icon(
              onPressed: () => _rename(name),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text(context.tr.common.rename),
            ),
          ],
        ),
      ),
      ListTile(
        leading: Icon(
          peerStatusIcon(status),
          size: 20,
          color: peerStatusColor(status, theme),
        ),
        title: Text(_peerStatusWord(status).said(context.tr)),
        subtitle: peer?.error == null ? null : SelectableText(peer!.error!),
        // The row's action, beside the status it acts on.
        trailing: PeerConnectButton(
          hub: hub,
          deviceId: widget.deviceId,
          status: status,
        ),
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
      // The peer's key, as this device stores it.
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
      // This device's own — the other side of the same comparison.
      SectionHeader(context.tr.devices.thisDevice),
      _FingerprintLine(hub.identity.fingerprint),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: mutedParagraph(
          context,
          context.tr.devices.aFingerprintIsACode(name: name),
        ),
      ),
      // The row's destructive action, at the end of the page the way a
      // destructive action ends a page. A successful one leaves nothing for
      // this screen to stand in for.
      const Divider(),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: switch (ref.watch(mayRevokeProvider(widget.deviceId)).value) {
          null => null,
          false => mutedParagraph(
            context,
            context.tr.devices.pairedByIcloudSync,
          ),
          true => Center(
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

/// Revoking asks first, wherever it is asked from. The row on the Sync page
/// and the device's own page share this one dialog, so the two wordings (and
/// the promise about what a revoke does not do) cannot drift apart; the
/// revoke's own failure is its catch, where the row's connect and disconnect
/// go through `catchAndSay` — [say]'s rule holds for every verb under a
/// button. False leaves both surfaces as they were: not revoked, not popped.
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

/// A fingerprint as a row: the key icon, the grouped hex, and the copy
/// affordance. One shape for both fingerprints, so neither looks like more.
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
