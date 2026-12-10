import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/omada_ordering.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/selection.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../widgets/destructive_button.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";

const _app = AppAddress();

/// Settings > General: how the app looks, Omada's app-wide defaults,
/// temporary chats, the environment, updates, and deleting every chat.
class GeneralSettings extends StatelessWidget {
  const GeneralSettings({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    children: const [
      _AppearanceSection(),
      Divider(),
      _OmadaSection(),
      Divider(),
      _TempChatSection(),
      _EnvironmentSection(),
      // Draws its own divider, since a platform that updates itself by
      // other means has nothing to put under one.
      _UpdatesSection(),
      Divider(),
      _AdvancedSection(),
      Divider(),
      _DeleteAllChats(),
    ],
  );
}

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        context.tr(SettingsPhrase.appearance),
        description: context.tr(SettingsPhrase.howTheAppLooks),
      ),
      ScopedChoice(
        setting: SettingKeys.appTheme,
        at: _app,
        title: context.tr(SettingsPhrase.theme),
        segmented: true,
        options: {
          for (final theme in AppTheme.values) theme: context.tr(theme.label),
        },
      ),
      ScopedChoice(
        setting: SettingKeys.language,
        at: _app,
        title: context.tr(SettingsPhrase.appLanguage),
        // A language is named in its own words; only "System" is not one.
        options: {
          for (final language in AppLanguage.values)
            language: language == AppLanguage.system
                ? context.tr(CommonPhrase.system)
                : language.label,
        },
      ),
      // Discovery rather than decoration: the chips are the one place a
      // `/skill` or `@agent` is named before its trigger is typed.
      ScopedSwitch(
        setting: SettingKeys.showCommandChips,
        at: _app,
        title: context.tr(SettingsPhrase.showCommandChipsInStart),
        subtitle: context.tr(SettingsPhrase.namesTheCommandsAndAgents),
      ),
    ],
  );
}

/// What a new project starts as, how deep its agent rounds may go, and the
/// scheduling a project that never chose runs under. A project's own page
/// overrides the last two.
class _OmadaSection extends StatelessWidget {
  const _OmadaSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr(SettingsPhrase.omada),
          description: context.tr(SettingsPhrase.teamChatsSeveralNamedAgents),
        ),
        ScopedSwitch(
          setting: SettingKeys.omadaByDefault,
          at: _app,
          title: context.tr(SettingsPhrase.onByDefaultForNew),
          subtitle: context.tr(SettingsPhrase.theNewProjectDialogStarts),
        ),
        const OmadaRows(at: _app),
      ],
    );
  }
}

/// How rounds run at [at] where Omada is on: their order, and how many
/// waves one may run.
class OmadaRows extends ConsumerWidget {
  const OmadaRows({super.key, required this.at});

  final ScopeAddress at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordering =
        scopeOf(ref, at).resolve(SettingKeys.omadaOrdering) ??
        defaultOmadaOrdering;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdvancedRow(
          title: context.tr(SettingsPhrase.defaultRoundOrder),
          values: const [AdvancedSetting(SettingKeys.omadaOrdering)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedChoice(
                setting: SettingKeys.omadaOrdering,
                at: at,
                title: context.tr(SettingsPhrase.defaultRoundOrder),
                options: context.tr.labels(omadaOrderingLabels),
                unsetMeans: defaultOmadaOrdering,
              ),
              Footnote(context.tr(omadaOrderingDescriptions[ordering]!)),
            ],
          ),
        ),
        AdvancedRow(
          title: context.tr(SettingsPhrase.maxGenerationsPerRound),
          values: const [AdvancedSetting(SettingKeys.omadaMaxGenerations)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedCount(
                setting: SettingKeys.omadaMaxGenerations,
                at: at,
                title: context.tr(SettingsPhrase.maxGenerationsPerRound),
                stops: SettingKeys.omadaGenerationStops,
              ),
              Footnote(context.tr(SettingsPhrase.howManyWavesOfAgent)),
            ],
          ),
        ),
      ],
    );
  }
}

class _TempChatSection extends ConsumerWidget {
  const _TempChatSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(appSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr(ShellPhrase.temporaryChats),
          description: context.tr(SettingsPhrase.chatsThatAreHiddenAnd),
        ),
        ScopedChoice(
          setting: SettingKeys.tempChatTtl,
          at: _app,
          title: context.tr(ShellPhrase.deleteChatsAfter),
          options: context.tr.labels(tempChatTtlLabels),
          // The setter re-anchors every chat to now, so the badges appear at
          // once.
          write: notifier.setTempChatTtl,
        ),
      ],
    );
  }
}

/// What every command runs under. Draws its own divider, as it is hidden
/// with it.
class _EnvironmentSection extends StatelessWidget {
  const _EnvironmentSection();

  @override
  Widget build(BuildContext context) => AdvancedRow(
    title: context.tr(SettingsPhrase.environment),
    values: [const AdvancedSetting(SettingKeys.environment)],
    at: _app,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        SectionHeader(
          context.tr(SettingsPhrase.environment),
          description: context.tr(SettingsPhrase.passedToEveryCommandThe),
        ),
        const ScopedEnvironment(setting: SettingKeys.environment, at: _app),
      ],
    ),
  );
}

/// Whether Settings draws the advanced settings: only what is drawn
/// changes, since each holds a default that needs no tuning.
class _AdvancedSection extends StatelessWidget {
  const _AdvancedSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        context.tr(SettingsPhrase.advancedSettings),
        description: context.tr(SettingsPhrase.settingsWhoseDefaultsSuitAlmost),
      ),
      ScopedSwitch(
        setting: SettingKeys.showAdvanced,
        at: _app,
        title: context.tr(SettingsPhrase.show),
      ),
    ],
  );
}

/// The app keeping itself current, where the platform's half exists — the
/// three desktops. Drawn nowhere else and saying nothing: a phone reaches its
/// newest build by means of its own.
class _UpdatesSection extends ConsumerWidget {
  const _UpdatesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(appUpdateHostProvider).available) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        SectionHeader(
          context.tr(CommonPhrase.update),
          description: context.tr(SettingsPhrase.checkedWhenTheAppStarts),
        ),
        ScopedSwitch(
          setting: SettingKeys.autoUpdate,
          at: _app,
          title: context.tr(SettingsPhrase.automaticallyUpdate),
          subtitle: context.tr(SettingsPhrase.lookForANewerRelease),
        ),
      ],
    );
  }
}

class _DeleteAllChats extends ConsumerWidget {
  const _DeleteAllChats();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(tr(SettingsPhrase.dangerZone)),
        DestructiveButton(
          icon: Icons.delete_forever,
          label: context.tr(SettingsPhrase.deleteAllChats),
          confirmTitle: context.tr(SettingsPhrase.deleteAllChatsQuestion),
          confirmMessage: context.tr(
            SettingsPhrase.thisPermanentlyRemovesEveryChat,
          ),
          confirmOf: () async {
            final count = (await ref.read(chatListProvider.future)).length;
            return count == 0
                ? (
                    message: tr(SettingsPhrase.thereAreNoChatsTo),
                    confirmLabel: null,
                  )
                : (
                    message: tr.count(
                      count,
                      SettingsPhrase.thisPermanentlyRemovesNChat,
                      SettingsPhrase.thisPermanentlyRemovesNChats,
                    ),
                    confirmLabel: tr(SettingsPhrase.deleteAll),
                  );
          },
          onConfirmed: () async {
            final repository = ref.read(chatRepositoryProvider);
            // The sidebar's list follows the repository's deletions.
            ref.read(selectedChatIdProvider.notifier).select(null);
            await repository.deleteAllChats();
          },
        ),
      ],
    );
  }
}
