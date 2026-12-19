import "package:entoli_core/view/translation.dart";
import "package:entoli_core/transcript/reader.dart" show RefReader;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../profile/profile_page.dart";
import "about_settings.dart";
import "agents_settings.dart";
import "browser_settings.dart";
import "cephalon_settings.dart";
import "data_settings.dart";
import "general_settings.dart";
import "integrations_settings.dart";
import "llm_settings.dart";
import "mcp_settings.dart";
import "memory_settings.dart";
import "on_device_settings.dart";
import "provider_settings.dart";
import "settings_category.dart";
import "settings_part_page.dart";
import "skills_settings.dart";
import "sync_settings.dart";
import "terminal_settings.dart";
import "trigger_settings.dart";
import "voice_settings.dart";

/// [category]'s page, in either of Settings' layouts.
SettingsCategoryPage settingsPageOf(SettingsCategory category, {Key? key}) =>
    switch (category) {
      SettingsCategory.profile => _ProfileSettings(key: key),
      SettingsCategory.general => GeneralSettings(key: key),
      SettingsCategory.providers => ProviderSettings(key: key),
      SettingsCategory.onDevice => OnDeviceSettings(key: key),
      SettingsCategory.llms => LlmSettings(key: key),
      SettingsCategory.images => ImageSettings(key: key),
      SettingsCategory.memory => MemorySettings(key: key),
      SettingsCategory.voice => VoiceSettings(key: key),
      SettingsCategory.cephalon => CephalonSettings(key: key),
      SettingsCategory.triggers => TriggerSettings(key: key),
      SettingsCategory.agents => AgentsSettingsPage(key: key),
      SettingsCategory.skills => SkillsSettingsPage(key: key),
      SettingsCategory.integrations => IntegrationsSettings(key: key),
      SettingsCategory.mcp => McpSettings(key: key),
      SettingsCategory.terminal => TerminalSettings(key: key),
      SettingsCategory.agentBrowser => BrowserSettings(key: key),
      SettingsCategory.sync => SyncSettings(key: key),
      SettingsCategory.data => DataSettings(key: key),
      SettingsCategory.welcome => _WelcomeSettings(key: key),
      SettingsCategory.shortcuts => ShortcutsSettings(key: key),
      SettingsCategory.about => AboutSettings(key: key),
    };

extension OfferedCategory on SettingsCategory {
  /// Whether the category is listed and opened: its page passes the
  /// filters, and so does one of its sections.
  bool offered(WidgetRef ref) => ref.watch(_offeredProvider(this));
}

/// A provider of its own, so the list rebuilds when a category's answer
/// changes, not on every write to a setting a row reads.
final _offeredProvider = Provider.family<bool, SettingsCategory>(
  (ref, category) => settingsPageOf(category).verdict(RefReader(ref)).shown,
);

/// The profile, as the draft page its card opens.
class _ProfileSettings extends SettingsCategoryPage {
  const _ProfileSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.profile;

  @override
  bool get scrolls => false;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("profile", ProfilePage.inSettings()),
  ];
}

/// The welcome tour, which is not settings and opens as a page of its own.
class _WelcomeSettings extends SettingsCategoryPage {
  const _WelcomeSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.welcome;

  @override
  bool get scrolls => false;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("welcome.tour", _TakeTheTour()),
  ];
}

class _TakeTheTour extends StatelessWidget {
  const _TakeTheTour();

  @override
  Widget build(BuildContext context) => Center(
    child: FilledButton(
      onPressed: () => Navigator.of(context).pushNamed(welcomeRoute),
      child: Text(context.tr.settings.takeTheWelcomeTour),
    ),
  );
}
