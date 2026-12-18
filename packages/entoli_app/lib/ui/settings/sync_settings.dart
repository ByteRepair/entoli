import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/devices/paired_devices.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/pairing.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/translation.dart";
import "../../core/platform/form_factor.dart";
import "../../data/sync/peers.dart" show PeerState;
import "../../providers.dart";
import "../widgets/resettable_field.dart";
import "../widgets/paired_device_row.dart";
import "../widgets/section_header.dart";
import "../widgets/opener_row.dart";
import "advanced_row.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";
import "paired_device_page.dart";
import "sync_pairing.dart";

/// The Sync category: this device's name, then how to pair a new device, the
/// paired-device list, and the relay and TURN rows for reaching peers over
/// the internet.
class SyncSettings extends SettingsCategoryPage {
  const SyncSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.sync;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("sync.device", _DeviceSection()),
    SettingsSection("sync.pairing", _PairingSection()),
    SettingsSection("sync.paired", _PairedDevices()),
    SettingsSection("sync.offline", _OfflineSection()),
    SettingsSection("sync.mcp", _McpServersSection()),
    _KeepAlivePart(),
    SettingsSection.ofRows(
      "sync.advanced",
      rows: [_AutoConnectRow(), _IcloudRow(), _RelayRow(), _TurnRow()],
    ),
  ];
}

/// The phones freeze the process with the screen, so only they have a
/// keep-alive to switch.
class _KeepAlivePart extends SettingsSection {
  const _KeepAlivePart() : super("sync.keepAlive", const _KeepAliveSection());

  @override
  bool supported(SettingReader reader) => isPhone;
}

class _DeviceSection extends ConsumerWidget {
  const _DeviceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        context.tr.settings.sync,
        description: context.tr.devices.pairWithAnotherDeviceTo,
      ),
      // The name the other device would file this one under with nothing
      // typed here, rather than a stand-in for it.
      _SettingText(
        context.tr.devices.deviceName,
        SettingKeys.deviceName,
        hint: ref.watch(syncHubProvider).defaultDeviceName,
      ),
    ],
  );
}

/// Always here: a pairing in flight is its own screen, so pairing another
/// device is always one button away.
class _PairingSection extends ConsumerWidget {
  const _PairingSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        context.tr.devices.pairANewDevice,
        description: context.tr.devices.openAWindowAndShow,
      ),
      PairingControls(flow: ref.watch(pairingFlowProvider)),
    ],
  );
}

class _OfflineSection extends StatelessWidget {
  const _OfflineSection();

  @override
  Widget build(BuildContext context) => ScopedSwitch(
    setting: SettingKeys.keepChatsOffline,
    at: const AppAddress(),
    title: context.tr.devices.keepChatsOffline,
    subtitle: context.tr.devices.keepChatsOfflineHelp(
      megabytes: SettingKeys.keepOfflineMaxMegabytes,
    ),
  );
}

/// Off by default: a server's headers are as good as a password to it.
class _McpServersSection extends StatelessWidget {
  const _McpServersSection();

  @override
  Widget build(BuildContext context) => ScopedSwitch(
    setting: SettingKeys.syncMcpServers,
    at: const AppAddress(),
    title: context.tr.mcp.syncServers,
    subtitle: context.tr.mcp.syncServersDescription,
  );
}

class _KeepAliveSection extends StatelessWidget {
  const _KeepAliveSection();

  @override
  Widget build(BuildContext context) => ScopedSwitch(
    setting: SettingKeys.syncKeepAlive,
    at: const AppAddress(),
    title: context.tr.devices.keepConnectedOffScreen,
    subtitle: isAndroid
        ? context.tr.devices.holdOpenWithNotification
        : context.tr.devices.holdOpenWithLiveActivity,
  );
}

class _AutoConnectRow extends OneSettingRow<bool> {
  const _AutoConnectRow();

  @override
  Setting<bool> get setting => SettingKeys.syncAutoConnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedSwitch(
    setting: setting,
    at: at,
    title: context.tr.devices.connectAutomatically,
    subtitle: context.tr.devices.connectPairedDevicesWhen,
  );
}

/// Only where this build can reach iCloud.
class _IcloudRow extends OneSettingRow<bool> {
  const _IcloudRow();

  @override
  Setting<bool> get setting => SettingKeys.icloudSync;

  @override
  bool supported(SettingReader reader) =>
      reader.watch(syncHubProvider).cloud != null;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedSwitch(
    setting: setting,
    at: at,
    title: context.tr.devices.enableIcloudSync,
    subtitle: context.tr.devices.pairYourAppleDevices,
  );
}

class _RelayRow extends OneSettingRow<String> {
  const _RelayRow();

  @override
  Setting<String> get setting => SettingKeys.syncRelayUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final settings = ref.watch(appSettingsProvider);
    return AdvancedRow(
      title: tr.devices.internetRelay,
      values: values,
      at: at,
      child: OpenerRow(
        title: tr.devices.internetRelay,
        subtitle: settings.syncRelayUrl ?? tr.shell.notSet,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const RelaySettingsPage())),
      ),
    );
  }
}

class _TurnRow extends SettingsRowWidget {
  const _TurnRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.turnUrl),
    AdvancedSetting(SettingKeys.turnUsername),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final settings = ref.watch(appSettingsProvider);
    return AdvancedRow(
      title: tr.devices.turnServer,
      values: values,
      at: at,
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
    );
  }
}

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
  const _PairedDevices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(pairedDeviceGroupsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.devices.pairedDevices,
          description: groups.isEmpty
              ? context.tr.devices.noDevicesPairedYetPair
              : null,
        ),
        if (!groups.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: FilledButton.tonal(
              onPressed: ref.watch(connectAllProvider),
              child: Text(context.tr.devices.connectAll),
            ),
          ),
        ...pairedDeviceRows(
          groups,
          (device, {required kept}) => _PairedDevice(device, kept: kept),
        ),
      ],
    );
  }
}

/// A paired device's row, opening its page, with a way to revoke one iCloud
/// would not pair again.
class _PairedDevice extends ConsumerWidget {
  const _PairedDevice(this.device, {required this.kept});

  final PeerState device;

  /// Kept by iCloud Sync, which leaves it no Revoke.
  final bool kept;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = device.deviceId;
    return PairedDeviceRow(
      device,
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => PairedDevicePage(deviceId: id))),
      actions: [
        if (!kept)
          TextButton(
            onPressed: () => confirmRevokeDevice(
              context,
              device.name,
              () => ref.read(syncHubProvider).revoke(id),
            ),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(context.tr.devices.revoke),
          ),
      ],
    );
  }
}
