import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";

import "../../app/byte_repair.dart" show byteRepairRunProvider;
import "../../app/settings/scope.dart" show ProjectAddress;
import "../../providers.dart";
import "scoped.dart" show scopeOf;

/// The page's categories, in the order they are offered and the groups they
/// are offered in. Profile, drawn as a card, leads: the user before the app.
/// General, Providers, On-device, LLMs and Image Generation
/// are the app and the plumbing that answers a chat — everything an endpoint
/// is, where a model can run without a network, and everything a model is
/// asked to do; Memory, Voice
/// and Triggers are what a conversation does beyond the text; Agents and
/// Skills are what a message addresses by name; Terminal, Agent Browser and
/// Byte Repair are where commands run and pages open; Sync and Data are the device and all of it at once —
/// the chats, the settings and the workspaces as one file to keep; and
/// Welcome, Shortcuts and About are the app rather than anything it does,
/// which is why they are last.
enum SettingsCategory {
  profile("Profile", Icons.person_outline),
  general("General", Icons.tune),
  providers("Providers", Icons.cloud_outlined),
  onDevice("On-device", Icons.memory),
  llms("LLMs", Icons.auto_awesome_outlined),
  images("Image Generation", Icons.image_outlined),
  memory("Memory", Icons.psychology, dividerAbove: true),
  voice("Voice", Icons.graphic_eq),
  triggers("Triggers", Icons.alarm),
  agents("Agents", Icons.person_outline, dividerAbove: true),
  skills("Skills", Icons.extension),
  terminal("Terminal", Icons.terminal, dividerAbove: true),
  agentBrowser("Agent Browser", Icons.travel_explore),
  byteRepair("Byte Repair", Icons.verified_user),
  sync("Sync", Icons.sync, dividerAbove: true),
  data("Data", Icons.inventory_2_outlined),
  welcome("Welcome", Icons.waving_hand, dividerAbove: true),
  shortcuts("Shortcuts", Icons.keyboard_outlined),
  about("About", Icons.info_outline);

  const SettingsCategory(this.label, this.icon, {this.dividerAbove = false});

  final String label;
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
    onDevice =>
      ref.watch(localEngineProvider).available ||
          ref.watch(voiceProvider).hasModelCatalog,
    _ => true,
  };

  /// What keeps an advanced category listed with Advanced Settings hidden:
  /// the default project holding one of these. Terminal is one, the
  /// automatic setup having picked its driver; null for the rest.
  List<Setting>? get _advancedHolding => switch (this) {
    terminal => const [SettingKeys.sandbox, SettingKeys.permissions],
    _ => null,
  };

  bool _shownAsAdvanced(WidgetRef ref) {
    final holding = _advancedHolding;
    if (holding == null) return true;
    if (ref.watch(showAdvancedProvider)) return true;
    final defaultProject = scopeOf(ref, const ProjectAddress(null));
    return holding.any((setting) => defaultProject.own(setting) != null);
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
