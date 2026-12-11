import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/pairing.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/translation.dart";
import "../../core/platform/form_factor.dart";
import "../../data/sync/sync_hub.dart";
import "../../providers.dart";
import "../widgets/resettable_field.dart";
import "../widgets/peer_status.dart";
import "../widgets/section_header.dart";
import "../widgets/opener_row.dart";
import "advanced_row.dart";
import "scoped.dart";
import "paired_device_page.dart";
import "sync_pairing.dart";

/// The Sync category: this device's name, then how to pair a new device, the
/// paired-device list, and the relay and TURN rows for reaching peers over
/// the internet.
class SyncSettings extends ConsumerWidget {
  const SyncSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final settings = ref.watch(appSettingsProvider);
    final hub = ref.watch(syncHubProvider);
    return ListView(
      children: [
        SectionHeader(
          tr.settings.sync,
          description: tr.devices.pairWithAnotherDeviceTo,
        ),
        // The name the other device would file this one under with nothing
        // typed here, rather than a stand-in for it.
        _SettingText(
          tr.devices.deviceName,
          SettingKeys.deviceName,
          hint: hub.defaultDeviceName,
        ),
        const Divider(),
        // Always here: a pairing in flight is its own screen, so pairing
        // another device is always one button away.
        SectionHeader(
          tr.devices.pairANewDevice,
          description: tr.devices.openAWindowAndShow,
        ),
        PairingControls(flow: ref.watch(pairingFlowProvider)),
        const Divider(),
        _PairedDevices(hub: hub),
        const Divider(),
        ScopedSwitch(
          setting: SettingKeys.keepChatsOffline,
          at: const AppAddress(),
          title: tr.devices.keepChatsOffline,
          subtitle: tr.devices.keepChatsOfflineHelp(
            megabytes: SettingKeys.keepOfflineMaxMegabytes,
          ),
        ),
        // The phones freeze the process with the screen, so only they have a
        // keep-alive to switch.
        if (isPhone) ...[
          const Divider(),
          ScopedSwitch(
            setting: SettingKeys.syncKeepAlive,
            at: const AppAddress(),
            title: tr.devices.keepConnectedOffScreen,
            subtitle: isAndroid
                ? tr.devices.holdOpenWithNotification
                : tr.devices.holdOpenWithLiveActivity,
          ),
        ],
        AdvancedHeader(
          values: [_autoConnect, _icloud, _relay, ..._turn],
          at: AppAddress(),
          child: Divider(),
        ),
        ScopedSwitch(
          setting: SettingKeys.syncAutoConnect,
          at: const AppAddress(),
          title: tr.devices.connectAutomatically,
          subtitle: tr.devices.connectPairedDevicesWhen,
        ),
        if (hub.cloud != null)
          ScopedSwitch(
            setting: SettingKeys.icloudSync,
            at: const AppAddress(),
            title: tr.devices.enableIcloudSync,
            subtitle: tr.devices.pairYourAppleDevices,
          ),
        AdvancedRow(
          title: tr.devices.internetRelay,
          values: const [_relay],
          at: const AppAddress(),
          child: OpenerRow(
            title: tr.devices.internetRelay,
            subtitle: settings.syncRelayUrl ?? tr.shell.notSet,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RelaySettingsPage()),
            ),
          ),
        ),
        AdvancedRow(
          title: tr.devices.turnServer,
          values: _turn,
          at: const AppAddress(),
          // The password goes with the server it was for.
          reset: () async {
            await ref.read(appSettingsProvider.notifier).putAll({
              SettingKeys.turnUrl: null,
              SettingKeys.turnUsername: null,
            });
            await ref.read(appSecretsProvider).setTurnPassword(null);
          },
          child: OpenerRow(
            title: tr.devices.turnServer,
            subtitle: settings.turnUrl ?? tr.shell.notSet,
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const TurnSettingsPage())),
          ),
        ),
      ],
    );
  }
}

const _autoConnect = AdvancedSetting(SettingKeys.syncAutoConnect);
const _icloud = AdvancedSetting(SettingKeys.icloudSync);
const _relay = AdvancedSetting(SettingKeys.syncRelayUrl);
const _turn = [
  AdvancedSetting(SettingKeys.turnUrl),
  AdvancedSetting(SettingKeys.turnUsername),
];

/// An app-level text setting under its caption, unset where it is empty.
class _SettingText extends ConsumerStatefulWidget {
  const _SettingText(this.title, this.setting, {this.hint});

  final String title;
  final Setting<String> setting;
  final String? hint;

  @override
  ConsumerState<_SettingText> createState() => _SettingTextState();
}

class _SettingTextState extends ConsumerState<_SettingText> {
  late final _text = TextEditingController(
    text: ref.read(appSettingsProvider).doc.read(widget.setting) ?? "",
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _write(String value) => ref
      .read(appSettingsProvider.notifier)
      .put(widget.setting, value.isEmpty ? null : value);

  @override
  Widget build(BuildContext context) {
    final field = TextFormField(
      controller: _text,
      decoration: InputDecoration(hintText: widget.hint, isDense: true),
      onChanged: _write,
    );
    return LabelledField(
      label: widget.title,
      child: ResettableField(
        reset: scopeOf(ref, const AppAddress()).resetOf(
          widget.setting,
          title: widget.title,
          write: (value) => _type(value ?? ""),
        ),
        child: field,
      ),
    );
  }

  /// Puts [value] in the field and writes it, as typing it would.
  void _type(String value) {
    _text.text = value;
    _write(value);
  }
}

/// The Internet relay: the `wss://` URL both devices dial to pair across the
/// internet, where the local network cannot reach them.
class RelaySettingsPage extends StatelessWidget {
  const RelaySettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: context.tr.devices.internetRelay),
    body: ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: mutedParagraph(
            context,
            context.tr.devices.aWebSocketRelayForPairing,
          ),
        ),
        _SettingText(
          context.tr.devices.relayUrl,
          SettingKeys.syncRelayUrl,
          hint: "wss://relay.example.com",
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: mutedParagraph(
            context,
            context.tr.devices.anyRelayThatSpeaksThe,
          ),
        ),
      ],
    ),
  );
}

/// The TURN server, only about NAT traversal: pairing needs nothing here
/// when a direct connection works.
class TurnSettingsPage extends ConsumerWidget {
  const TurnSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final secrets = ref.watch(appSecretsProvider);
    return Scaffold(
      appBar: PageBar(title: context.tr.devices.turnServer),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: mutedParagraph(
              context,
              context.tr.devices.forNatTraversalBringYour,
            ),
          ),
          _SettingText(
            context.tr.devices.turnUrl,
            SettingKeys.turnUrl,
            hint: "turn:turn.example.com:3478",
          ),
          _SettingText(
            context.tr.devices.turnUsername,
            SettingKeys.turnUsername,
          ),
          LabelledField(
            label: context.tr.devices.turnPassword,
            // In the secret store, not settings, so it does not ride a
            // backup.
            child: TextFormField(
              initialValue: secrets.turnPassword ?? "",
              obscureText: true,
              decoration: const InputDecoration(isDense: true),
              onChanged: (value) =>
                  secrets.setTurnPassword(value.isEmpty ? null : value),
            ),
          ),
        ],
      ),
    );
  }
}

class _PairedDevices extends ConsumerWidget {
  const _PairedDevices({required this.hub});

  final SyncHub hub;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One source for both membership and status, so a device paired while
    // the page is open appears on it.
    final peers = ref.watch(syncPeersProvider).values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.devices.pairedDevices,
          description: peers.isEmpty
              ? context.tr.devices.noDevicesPairedYetPair
              : null,
        ),
        if (peers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: FilledButton.tonal(
              onPressed: peers.every((peer) => peer.status.isEngaged)
                  ? null
                  : hub.connectAll,
              child: Text(context.tr.devices.connectAll),
            ),
          ),
        for (final peer in peers) _PairedDeviceRow(hub: hub, peer: peer),
      ],
    );
  }
}

class _PairedDeviceRow extends ConsumerWidget {
  const _PairedDeviceRow({required this.hub, required this.peer});

  final SyncHub hub;
  final PeerState peer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = peer.status;
    final theme = Theme.of(context);
    final note = status == PeerStatus.connecting
        ? status.word.said(context.tr)
        : peer.error;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PairedDevicePage(deviceId: peer.deviceId),
          ),
        ),
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(status.icon, size: 16, color: status.color(theme)),
                const SizedBox(width: 8),
                Expanded(child: Text(peer.name)),
                PeerConnectButton(
                  hub: hub,
                  deviceId: peer.deviceId,
                  status: status,
                ),
                if (ref.watch(cloudKeepsProvider(peer.deviceId)).value == false)
                  TextButton(
                    onPressed: () => confirmRevokeDevice(
                      context,
                      peer.name,
                      () => hub.revoke(peer.deviceId),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    child: Text(context.tr.devices.revoke),
                  ),
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(left: 24, right: 8),
                child: SelectableText(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: status.color(theme),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
