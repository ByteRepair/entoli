import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/pairing.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/platform/form_factor.dart";
import "../../data/sync/sync_hub.dart";
import "../../providers.dart";
import "../widgets/resettable_field.dart";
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
    final settings = ref.watch(appSettingsProvider);
    final hub = ref.watch(syncHubProvider);
    return ListView(
      children: [
        SectionHeader(
          "Sync",
          description:
              "Pair with another device to mirror chats and take "
              "remote control. Chats stay on their home device; nothing of "
              "one is written to disk here unless it is kept offline.",
        ),
        // The name the other device would file this one under with nothing
        // typed here, rather than a stand-in for it.
        _SettingText(
          "Device name",
          SettingKeys.deviceName,
          hint: hub.defaultDeviceName,
        ),
        const Divider(),
        // Always here: a pairing in flight is its own screen, so pairing
        // another device is always one button away.
        SectionHeader(
          "Pair a new device",
          description:
              "Open a window and show the code, or paste a code "
              "from another device.",
        ),
        PairingControls(flow: ref.watch(pairingFlowProvider)),
        const Divider(),
        _PairedDevices(hub: hub),
        const Divider(),
        const ScopedSwitch(
          setting: SettingKeys.keepChatsOffline,
          at: AppAddress(),
          title: "Keep Chats Offline",
          subtitle:
              "Keep paired devices' chats and their files here, to read and "
              "carry on while the device is away. A chat over 50 MB is kept "
              "only if its own settings say so.",
        ),
        // The phones freeze the process with the screen, so only they have a
        // keep-alive to switch.
        if (isPhone) ...[
          const Divider(),
          ScopedSwitch(
            setting: SettingKeys.syncKeepAlive,
            at: const AppAddress(),
            title: "Keep connected off screen",
            subtitle:
                "While a device is connected, hold the app open off screen "
                "${isAndroid ? "with a notification naming it and a Disconnect action" : "with a Live Activity naming it, whose stop disconnects off screen"}. "
                "Costs battery for as long as the connection lasts.",
          ),
        ],
        AdvancedHeader(
          values: [_autoConnect, _icloud, _relay, ..._turn],
          at: AppAddress(),
          child: Divider(),
        ),
        const ScopedSwitch(
          setting: SettingKeys.syncAutoConnect,
          at: AppAddress(),
          title: "Connect automatically",
          subtitle:
              "Connect paired devices when Entoli opens, and again when one "
              "drops. One you disconnect stays so until you connect it, or "
              "either device restarts Entoli.",
        ),
        if (hub.cloud != null)
          const ScopedSwitch(
            setting: SettingKeys.icloudSync,
            at: AppAddress(),
            title: "Enable iCloud Sync",
            subtitle:
                "Pair your Apple devices by themselves, and reach them away "
                "from home. Any device signed in to your Apple Account with "
                "Entoli on it can then use this one's chats, and stays paired "
                "while this is on.",
          ),
        AdvancedRow(
          title: "Internet relay",
          values: const [_relay],
          at: const AppAddress(),
          child: OpenerRow(
            title: "Internet relay",
            subtitle: settings.syncRelayUrl ?? "Not set",
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RelaySettingsPage()),
            ),
          ),
        ),
        AdvancedRow(
          title: "TURN server",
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
            title: "TURN server",
            subtitle: settings.turnUrl ?? "Not set",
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
    appBar: PageBar(title: "Internet relay"),
    body: ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: mutedParagraph(
            context,
            "A WebSocket relay for pairing when the devices are not on "
            "the same network. Both dial the same room, derived from the "
            "pairing secret, so the relay sees nothing readable.",
          ),
        ),
        const _SettingText(
          "Relay URL",
          SettingKeys.syncRelayUrl,
          hint: "wss://relay.example.com",
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: mutedParagraph(
            context,
            "Any relay that speaks the room protocol works; "
            "tool/sync/sync_relay_server.dart is a reference one. Leave "
            "empty when the devices meet over the local network or "
            "manual paste.",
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
      appBar: PageBar(title: "TURN server"),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: mutedParagraph(
              context,
              "For NAT traversal. Bring your own, a self-hosted coturn is "
              "recommended. Without one, symmetric-NAT pairs fail "
              "honestly.",
            ),
          ),
          const _SettingText(
            "TURN URL",
            SettingKeys.turnUrl,
            hint: "turn:turn.example.com:3478",
          ),
          const _SettingText("TURN username", SettingKeys.turnUsername),
          LabelledField(
            label: "TURN password",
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
          "Paired devices",
          description: peers.isEmpty
              ? "No devices paired yet. Pair a new device above."
              : null,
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
    final failure = peer.error;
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
                Icon(
                  peerStatusIcon(status),
                  size: 16,
                  color: peerStatusColor(status, theme),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(peer.name)),
                PeerConnectButton(
                  hub: hub,
                  deviceId: peer.deviceId,
                  status: status,
                ),
                if (ref.watch(mayRevokeProvider(peer.deviceId)).value ?? false)
                  TextButton(
                    onPressed: () => confirmRevokeDevice(
                      context,
                      peer.name,
                      () => hub.revoke(peer.deviceId),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    child: const Text("Revoke"),
                  ),
              ],
            ),
            if (failure != null)
              Padding(
                padding: const EdgeInsets.only(left: 24, right: 8),
                child: SelectableText(
                  failure,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
