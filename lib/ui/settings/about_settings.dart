import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/brand.dart" show madeBy;
import "package:entoli_core/view/theme.dart" show appTitle;
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../app_command.dart";
import "../widgets/app_mark.dart";
import "../widgets/section_header.dart";
import "../widgets/opener_row.dart";
import "privacy_policy_page.dart";

final _repository = Uri.parse("https://github.com/ByteRepair/entoli");

/// What this build is, who made it, and where the source is. The libraries are
/// Flutter's own licence page rather than a list kept here — see "What the app
/// is".
class AboutSettings extends ConsumerWidget {
  const AboutSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(appVersionProvider);
    return ListView(
      children: [
        SectionHeader(context.tr(SettingsPhrase.about)),
        ListTile(
          leading: const AppMark(size: 40),
          title: const Text(appTitle),
          subtitle: version == null
              ? null
              : Text(
                  context.tr(SettingsPhrase.versionVersion, {
                    "version": version,
                  }),
                ),
        ),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(context.tr(madeBy)),
        ),
        ListTile(
          leading: const Icon(Icons.code),
          title: Text(context.tr(SettingsPhrase.sourceOnGitHub)),
          subtitle: Text("$_repository"),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => ref.read(linkOpenerProvider).open(context, _repository),
        ),
        OpenerRow(
          icon: Icons.privacy_tip_outlined,
          title: context.tr(SettingsPhrase.privacyPolicy),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyPage())),
        ),
        OpenerRow(
          icon: Icons.balance_outlined,
          title: context.tr(SettingsPhrase.openSourceLibraries),
          subtitle: context.tr(SettingsPhrase.everythingEntoliIsBuiltOn),
          onTap: () => showLicensePage(
            context: context,
            applicationName: appTitle,
            applicationVersion: version,
            applicationIcon: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: AppMark(size: 48),
            ),
            applicationLegalese: context.tr(madeBy),
          ),
        ),
      ],
    );
  }
}

/// The keyboard shortcuts, on every platform: a phone or tablet can have a
/// keyboard attached, and then they work there too.
class ShortcutsSettings extends StatelessWidget {
  const ShortcutsSettings({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      SectionHeader(context.tr(SettingsPhrase.keyboardShortcuts)),
      for (final item in appItems)
        if (item.key case final key?)
          ListTile(
            title: Text(context.tr(item.title)),
            trailing: _Keys(key.caps),
          ),
    ],
  );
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
