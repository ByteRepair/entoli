import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/translation.dart";

/// The page's categories, in the order and groups they are offered in: the
/// user first, the app's own last.
enum SettingsCategory {
  profile(Icons.person_outline),
  general(Icons.tune),
  providers(Icons.cloud_outlined),
  onDevice(Icons.memory),
  llms(Icons.auto_awesome_outlined),
  images(Icons.image_outlined),
  voice(Icons.graphic_eq),
  memory(Icons.psychology, dividerAbove: true),
  triggers(Icons.alarm),
  agents(Icons.person_outline, dividerAbove: true),
  skills(Icons.extension),
  integrations(Icons.hub_outlined),
  mcp(Icons.dns_outlined),
  terminal(Icons.terminal, dividerAbove: true),
  agentBrowser(Icons.travel_explore),
  sync(Icons.sync, dividerAbove: true),
  data(Icons.inventory_2_outlined),
  welcome(Icons.waving_hand, dividerAbove: true),
  shortcuts(Icons.keyboard_outlined),
  about(Icons.info_outline);

  const SettingsCategory(this.icon, {this.dividerAbove = false});

  Phrase get label => Phrase(
    (tr) => switch (this) {
      profile => tr.chat.profile,
      general => tr.settings.general,
      providers => tr.settings.providers,
      onDevice => tr.catalog.onDevice,
      llms => tr.settings.llms,
      images => tr.settings.imageGenerationTitle,
      voice => tr.chat.voice,
      memory => tr.catalog.memory,
      triggers => tr.catalog.triggers,
      agents => tr.model.agents,
      skills => tr.model.skills,
      integrations => tr.catalog.integrations,
      mcp => tr.catalog.mcpServers,
      terminal => tr.settings.terminal,
      agentBrowser => tr.settings.agentBrowserTitle,
      sync => tr.settings.sync,
      data => tr.settings.data,
      welcome => tr.settings.welcome,
      shortcuts => tr.settings.shortcuts,
      about => tr.settings.about,
    },
  );
  final IconData icon;

  /// A divider drawn above the category's tile, where one group of categories
  /// ends and another begins.
  final bool dividerAbove;
}

/// The route Settings is reached by, registered with the app's `MaterialApp`
/// (`appRoute`): a page that opens Settings names it rather than building it.
const settingsRoute = "/settings";

/// The welcome tour replayed, by name for the same reason.
const welcomeRoute = "/welcome";

/// A paired device's settings, by name: the paired device's own page opens it
/// and the settings pages it builds reach back to that page.
const pairedDeviceSettingsRoute = "/paired-settings";

/// What [pairedDeviceSettingsRoute] opens on: the device and the name its page
/// calls it by.
typedef PairedDeviceSettingsArgs = ({String deviceId, String name});

Future<void> openPairedDeviceSettings(
  BuildContext context, {
  required String deviceId,
  required String name,
}) => Navigator.of(context).pushNamed(
  pairedDeviceSettingsRoute,
  arguments: (deviceId: deviceId, name: name),
);

/// What [settingsRoute] opens at: [category] alone where [focus], the way a
/// setup row or a bar points at one thing to set.
typedef SettingsArgs = ({SettingsCategory? category, bool focus});

Future<void> openSettings(
  BuildContext context, {
  SettingsCategory? category,
  bool focus = false,
}) {
  if (category == SettingsCategory.welcome) {
    return Navigator.of(context).pushNamed(welcomeRoute);
  }
  return Navigator.of(
    context,
  ).pushNamed(settingsRoute, arguments: (category: category, focus: focus));
}
