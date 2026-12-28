import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart" show pairedSettingsOriginProvider;
import "../widgets/section_header.dart";
import "settings_category.dart";
import "settings_pages.dart";

/// The categories a paired device's page draws at its origin: the app-level
/// settings that are shared and can be changed from either device. The rest of
/// Settings is this device's own (sync, on-device models, provider keys) or a
/// file on it.
const pairedCategories = [
  SettingsCategory.general,
  SettingsCategory.llms,
  SettingsCategory.images,
  SettingsCategory.memory,
];

/// A paired device's app settings, drawn with the same pages as Settings at
/// that device's origin: what is shared lands there, what it keeps to itself
/// is greyed.
class PairedDeviceSettingsPage extends StatelessWidget {
  const PairedDeviceSettingsPage({
    super.key,
    required this.deviceId,
    required this.name,
  });

  final String deviceId;
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: context.tr.devices.settingsOn(name: name)),
    body: atDevice(
      deviceId,
      ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: mutedParagraph(
              context,
              context.tr.devices.settingsSharedCanBeChanged(name: name),
            ),
          ),
          for (final category in pairedCategories)
            ListTile(
              leading: Icon(category.icon),
              title: Text(category.label.said(context.tr)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PairedDeviceCategoryPage(
                    deviceId: deviceId,
                    name: name,
                    category: category,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// One category of a paired device's settings, its page drawn at that device's
/// origin.
class PairedDeviceCategoryPage extends StatelessWidget {
  const PairedDeviceCategoryPage({
    super.key,
    required this.deviceId,
    required this.name,
    required this.category,
  });

  final String deviceId;
  final String name;
  final SettingsCategory category;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: category.label.said(context.tr)),
    body: atDevice(deviceId, settingsPageOf(category)),
  );
}

/// [child] with every settings row it builds aimed at [deviceId]'s document:
/// what the scoped widgets and the filters read as that device's.
Widget atDevice(String deviceId, Widget child) => ProviderScope(
  overrides: [
    pairedSettingsOriginProvider.overrideWithValue(
      SettingsOrigin.device(deviceId),
    ),
  ],
  child: child,
);
