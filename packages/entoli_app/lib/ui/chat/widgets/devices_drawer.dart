import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/devices/paired_devices.dart";
import "../../../core/l10n/translation.dart";
import "../../settings/settings_category.dart";
import "../../widgets/opener_row.dart";
import "../../widgets/paired_device_row.dart";

Future<void> openDevices(BuildContext context) => openDrawer(
  context,
  (_) => const DevicesDrawer(),
  anchor: DrawerAnchor.narrow,
);

/// The paired devices, to connect and disconnect, and the way to the rest of
/// what Settings > Sync does with them.
class DevicesDrawer extends ConsumerWidget {
  const DevicesDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    return Scaffold(
      appBar: PageBar(
        title: tr.devices.devices,
        actions: [
          PageAction.text(
            label: tr.devices.connectAll,
            onPressed: ref.watch(connectAllProvider),
          ),
        ],
      ),
      body: ListView(
        children: [
          ...pairedDeviceRows(
            ref.watch(pairedDeviceGroupsProvider),
            (device, {required kept}) => PairedDeviceRow(device),
          ),
          const Divider(),
          OpenerRow(
            icon: Icons.settings_outlined,
            title: tr.devices.syncSettings,
            onTap: () => _openSettings(context),
          ),
        ],
      ),
    );
  }

  /// In the drawer's place, so going back is to what was under it.
  void _openSettings(BuildContext context) {
    Navigator.of(context).pop();
    openSettings(context, category: SettingsCategory.sync);
  }
}
