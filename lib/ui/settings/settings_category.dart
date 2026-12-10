import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";

import "../../app/byte_repair.dart" show byteRepairRunProvider;
import "../../app/settings/scope.dart" show ProjectAddress;
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "scoped.dart" show scopeOf;

/// The page's categories, in the order they are offered and the groups they
/// are offered in. Profile, drawn as a card, leads: the user before the app.
/// General, Providers, On-device, LLMs and Image Generation
/// are the app and the plumbing that answers a chat — everything an endpoint
/// is, where a model can run without a network, and everything a model is
/// asked to do; Memory, Voice
/// and Triggers are what a conversation does beyond the text; Agents,
/// Skills and Integrations are the agents and what they may reach, by name
/// or of the device; Terminal, Agent Browser and Byte Repair are where
/// commands run and pages open; Sync and Data are the device and all of it at once —
/// the chats, the settings and the workspaces as one file to keep; and
/// Welcome, Shortcuts and About are the app rather than anything it does,
/// which is why they are last.
enum SettingsCategory {
  profile(Icons.person_outline),
  general(Icons.tune),
  providers(Icons.cloud_outlined),
  onDevice(Icons.memory),
  llms(Icons.auto_awesome_outlined),
  images(Icons.image_outlined),
  memory(Icons.psychology, dividerAbove: true),
  voice(Icons.graphic_eq),
  triggers(Icons.alarm),
  agents(Icons.person_outline, dividerAbove: true),
  skills(Icons.extension),
  integrations(Icons.hub_outlined),
  terminal(Icons.terminal, dividerAbove: true),
  agentBrowser(Icons.travel_explore),
  byteRepair(Icons.verified_user),
  sync(Icons.sync, dividerAbove: true),
  data(Icons.inventory_2_outlined),
  welcome(Icons.waving_hand, dividerAbove: true),
  shortcuts(Icons.keyboard_outlined),
  about(Icons.info_outline);

  const SettingsCategory(this.icon, {this.dividerAbove = false});

  Phrase get label => Phrase(
    (tr) => switch (this) {
      SettingsCategory.profile => tr.chat.profile,
      SettingsCategory.general => tr.settings.general,
      SettingsCategory.providers => tr.settings.providers,
      SettingsCategory.onDevice => tr.catalog.onDevice,
      SettingsCategory.llms => tr.settings.llms,
      SettingsCategory.images => tr.settings.imageGenerationTitle,
      SettingsCategory.memory => tr.catalog.memory,
      SettingsCategory.voice => tr.chat.voice,
      SettingsCategory.triggers => tr.catalog.triggers,
      SettingsCategory.agents => tr.model.agents,
      SettingsCategory.skills => tr.model.skills,
      SettingsCategory.integrations => tr.catalog.integrations,
      SettingsCategory.terminal => tr.settings.terminal,
      SettingsCategory.agentBrowser => tr.settings.agentBrowserTitle,
      SettingsCategory.byteRepair => tr.settings.byteRepair,
      SettingsCategory.sync => tr.settings.sync,
      SettingsCategory.data => tr.settings.data,
      SettingsCategory.welcome => tr.settings.welcome,
      SettingsCategory.shortcuts => tr.settings.shortcuts,
      SettingsCategory.about => tr.settings.about,
    },
  );
  final IconData icon;

  /// A divider drawn above the category's tile, where one group of categories
  /// ends and another begins.
  final bool dividerAbove;

  /// Whether the category is listed and opened: this platform can do
  /// something it sets, and it is not an advanced category kept hidden.
  bool offered(WidgetRef ref) => _supported(ref) && _shownAsAdvanced(ref);

  /// Whether this platform can do anything the category sets. One it cannot
  /// is neither listed nor opened, so its page never has to say so.
  /// On-device holds the model server's downloads and the voice models', so
  /// a build with neither has no page to offer.
  bool _supported(WidgetRef ref) => switch (this) {
    agentBrowser => ref.watch(agentBrowserProvider).available,
    triggers => ref.watch(reminderAlarmsProvider).available,
    integrations => ref.watch(deviceIntegrationsProvider).all.isNotEmpty,
    onDevice =>
      ref.watch(localEngineProvider).available ||
          ref.watch(voiceProvider).hasModelCatalog,
    _ => true,
  };

  /// Terminal is the one advanced category, the automatic setup having
  /// picked its driver: listed while Advanced Settings is shown, while the
  /// Linux picked is not the setup's (none on a phone whose setup failed,
  /// the catalog being the way to install one), or while anything it sets
  /// in the default project differs from the default.
  bool _shownAsAdvanced(WidgetRef ref) {
    if (this != terminal || ref.watch(showAdvancedProvider)) return true;
    final rootfs = ref.watch(appSettingsProvider.select((s) => s.rootfsId));
    final linux = ref.watch(linuxHostProvider);
    // The setup's pick is the first in a phone's catalog; a desktop has none.
    final setUp = linux.runsLinux ? linux.catalog.first.id : null;
    if (rootfs != setUp) return true;
    final defaultProject = scopeOf(ref, const ProjectAddress(null));
    return _terminalSettings.any(defaultProject.offersReset);
  }

  /// Whether the category may not be left now: Byte Repair while its setup
  /// or an import runs.
  bool held(WidgetRef ref) =>
      this == byteRepair &&
      ref.watch(byteRepairRunProvider.select((run) => run.running));
}

/// The route Settings is reached by, registered once with the app's
/// `MaterialApp` (`appRoute`): a page that opens Settings — the welcome tour,
/// which Settings itself shows as a category — names it here rather than
/// building the page.
const settingsRoute = "/settings";

/// The welcome tour replayed, by name for the same reason: it opens
/// Settings' categories from its rows.
const welcomeRoute = "/welcome";

/// What [settingsRoute] opens at: [category] alone where [focus], the way a
/// setup row or a bar points at one thing to set.
typedef SettingsArgs = ({SettingsCategory? category, bool focus});

/// Open Settings, at [category] where there is one. The welcome tour is not
/// settings, and opens as a page of its own.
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

/// What Terminal sets in the default project.
const _terminalSettings = <Setting>[
  SettingKeys.sandbox,
  SettingKeys.permissions,
  SettingKeys.sandboxTemps,
  SettingKeys.sandboxCaches,
  SettingKeys.sandboxToolchains,
  SettingKeys.sandboxGit,
];
