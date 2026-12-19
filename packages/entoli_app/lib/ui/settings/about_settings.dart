import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/brand.dart" show madeBy;
import "package:entoli_core/view/theme.dart" show appTitle;
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../app_command.dart";
import "../cephalon/shortcut_label.dart";
import "../widgets/app_mark.dart";
import "../widgets/section_header.dart";
import "../widgets/opener_row.dart";
import "privacy_policy_page.dart";
import "settings_category.dart";
import "settings_part_page.dart";

final _repository = Uri.parse("https://github.com/ByteRepair/entoli");

/// What this build is, who made it, and where the source is. The libraries are
/// Flutter's own licence page rather than a list kept here — see "What the app
/// is".
class AboutSettings extends SettingsCategoryPage {
  const AboutSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.about;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("about.about", _AboutSection()),
  ];
}

class _AboutSection extends ConsumerWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(appVersionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(context.tr.settings.about),
        ListTile(
          leading: const AppMark(size: 40),
          title: const Text(appTitle),
          subtitle: version == null
              ? null
              : Text(context.tr.settings.versionVersion(version: version)),
        ),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(madeBy.said(context.tr)),
        ),
        ListTile(
          leading: const Icon(Icons.code),
          title: Text(context.tr.settings.sourceOnGitHub),
          subtitle: Text("$_repository"),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => ref.read(linkOpenerProvider).open(context, _repository),
        ),
        OpenerRow(
          icon: Icons.privacy_tip_outlined,
          title: context.tr.settings.privacyPolicy,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyPage())),
        ),
        OpenerRow(
          icon: Icons.balance_outlined,
          title: context.tr.settings.openSourceLibraries,
          subtitle: context.tr.settings.everythingEntoliIsBuiltOn,
          onTap: () => showLicensePage(
            context: context,
            applicationName: appTitle,
            applicationVersion: version,
            applicationIcon: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: AppMark(size: 48),
            ),
            applicationLegalese: madeBy.said(context.tr),
          ),
        ),
      ],
    );
  }
}

/// The keyboard shortcuts, on every platform: a phone or tablet can have a
/// keyboard attached, and then they work there too.
class ShortcutsSettings extends SettingsCategoryPage {
  const ShortcutsSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.shortcuts;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("shortcuts.shortcuts", _ShortcutsSection()),
  ];
}

class _ShortcutsSection extends ConsumerWidget {
  const _ShortcutsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cephalon = cephalonShortcut(ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(context.tr.settings.keyboardShortcuts),
        for (final item in appItems)
          if (item.key case final key?)
            ListTile(
              title: Text(item.title.said(context.tr)),
              trailing: _Keys(key.caps),
            ),
        // System-wide while Cephalon runs; not editable yet.
        if (cephalon.isNotEmpty)
          ListTile(
            title: Text(context.tr.settings.bringCephalonBarForward),
            trailing: _Keys(shortcutCaps(cephalon)),
          ),
      ],
    );
  }
}

/// A chord's keys, each on a cap of its own.
class _Keys extends StatelessWidget {
  const _Keys(this.caps);

  final List<String> caps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final cap in caps)
          Container(
            constraints: const BoxConstraints(minWidth: 28),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              cap,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium,
            ),
          ),
      ],
    );
  }
}
