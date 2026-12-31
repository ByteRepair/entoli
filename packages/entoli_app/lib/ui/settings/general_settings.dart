import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/omada_ordering.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/notice.dart";

import "../../app/selection.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../app/update_indicator.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../widgets/add_button_row.dart";
import "../widgets/destructive_button.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

class GeneralSettings extends SettingsCategoryPage {
  const GeneralSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.general;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("general.appearance", _AppearanceSection()),
    SettingsSection("general.omada", _OmadaSection()),
    SettingsSection("general.tempChats", _TempChatsAndEnvironment()),
    _UpdatesPart(),
    SettingsSection("general.advanced", _AdvancedSection()),
    _DeleteAllPart(),
  ];
}

/// Only this device's: it empties the chats read here, and a paired device's
/// page is not about them.
class _DeleteAllPart extends SettingsSection {
  const _DeleteAllPart() : super("general.deleteAll", const _DeleteAllChats());

  @override
  bool supported(SettingReader reader) =>
      originAt(reader, const AppAddress()).isHere;
}

/// Updates, where the platform's half exists: the three desktops.
class _UpdatesPart extends SettingsSection {
  const _UpdatesPart() : super("general.updates", const _UpdatesSection());

  @override
  bool supported(SettingReader reader) =>
      reader.watch(appUpdateHostProvider).available;
}

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        context.tr.settings.appearance,
        description: context.tr.settings.howTheAppLooks,
      ),
      ScopedChoice(
        setting: SettingKeys.appTheme,
        at: _app,
        title: context.tr.settings.theme,
        segmented: true,
        options: {
          for (final theme in AppTheme.values)
            theme: theme.label.said(context.tr),
        },
      ),
      ScopedChoice(
        setting: SettingKeys.language,
        at: _app,
        title: context.tr.settings.appLanguage,
        options: {
          for (final language in AppLanguage.values)
            language: language.label ?? context.tr.common.system,
        },
      ),
      // Discovery rather than decoration: the chips are the one place a
      // `/skill` or `@agent` is named before its trigger is typed.
      ScopedSwitch(
        setting: SettingKeys.showCommandChips,
        at: _app,
        title: context.tr.settings.showCommandChipsInStart,
        subtitle: context.tr.settings.namesTheCommandsAndAgents,
      ),
      ScopedSwitch(
        setting: SettingKeys.combinedProjectView,
        at: _app,
        title: context.tr.settings.combinedProjectView,
        subtitle: context.tr.settings.listsProjectsOfOneName,
      ),
      ScopedSwitch(
        setting: SettingKeys.showChapterRailButton,
        at: _app,
        title: context.tr.settings.showChapterRailButton,
        subtitle: context.tr.settings.opensTheChapterRail,
      ),
    ],
  );
}

/// A project's own page overrides the round depth and scheduling set here.
class _OmadaSection extends StatelessWidget {
  const _OmadaSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.settings.omada,
          description: context.tr.settings.teamChatsSeveralNamedAgents,
        ),
        ScopedSwitch(
          setting: SettingKeys.omadaByDefault,
          at: _app,
          title: context.tr.settings.onByDefaultForNew,
          subtitle: context.tr.settings.theNewProjectDialogStarts,
        ),
        const OmadaRows(at: _app),
      ],
    );
  }
}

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
          title: context.tr.settings.defaultRoundOrder,
          values: const [AdvancedSetting(SettingKeys.omadaOrdering)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedChoice(
                setting: SettingKeys.omadaOrdering,
                at: at,
                title: context.tr.settings.defaultRoundOrder,
                options: omadaOrderingLabels.said(context.tr),
                unsetMeans: defaultOmadaOrdering,
              ),
              Footnote(omadaOrderingDescriptions[ordering]!.said(context.tr)),
            ],
          ),
        ),
        AdvancedRow(
          title: context.tr.settings.maxGenerationsPerRound,
          values: const [AdvancedSetting(SettingKeys.omadaMaxGenerations)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedCount(
                setting: SettingKeys.omadaMaxGenerations,
                at: at,
                title: context.tr.settings.maxGenerationsPerRound,
                stops: SettingKeys.omadaGenerationStops,
              ),
              Footnote(context.tr.settings.howManyWavesOfAgent),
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
    final here = scopeOf(ref, _app).origin.isHere;
    final notifier = here ? ref.read(appSettingsProvider.notifier) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.shell.temporaryChats,
          description: context.tr.settings.chatsThatAreHiddenAnd,
        ),
        ScopedChoice(
          setting: SettingKeys.tempChatTtl,
          at: _app,
          title: context.tr.shell.deleteChatsAfter,
          options: tempChatTtlLabels.said(context.tr),
          // The setter re-anchors every chat to now, so the badges appear at
          // once; a paired device re-anchors its own.
          write: notifier?.setTempChatTtl,
        ),
      ],
    );
  }
}

/// Temporary chats, and under them the environment: an advanced row's reset
/// takes the right edge, so a page divider would run past the row's.
class _TempChatsAndEnvironment extends StatelessWidget {
  const _TempChatsAndEnvironment();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_TempChatSection(), _EnvironmentSection()],
  );
}

class _EnvironmentSection extends StatelessWidget {
  const _EnvironmentSection();

  @override
  Widget build(BuildContext context) => AdvancedRow(
    title: context.tr.settings.environment,
    values: const [AdvancedSetting(SettingKeys.environment)],
    at: _app,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        SectionHeader(
          context.tr.settings.environment,
          description: context.tr.settings.passedToEveryCommandThe,
        ),
        const ScopedEnvironment(setting: SettingKeys.environment, at: _app),
      ],
    ),
  );
}

/// Whether Settings draws the advanced settings: only what is drawn changes,
/// since each holds a default that needs no tuning.
class _AdvancedSection extends StatelessWidget {
  const _AdvancedSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        context.tr.settings.advancedSettings,
        description: context.tr.settings.settingsWhoseDefaultsSuitAlmost,
      ),
      ScopedSwitch(
        setting: SettingKeys.showAdvanced,
        at: _app,
        title: context.tr.settings.show,
      ),
    ],
  );
}

class _UpdatesSection extends ConsumerStatefulWidget {
  const _UpdatesSection();

  @override
  ConsumerState<_UpdatesSection> createState() => _UpdatesSectionState();
}

class _UpdatesSectionState extends ConsumerState<_UpdatesSection> {
  final _busy = ValueNotifier(false);

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  /// The check the user asked for: the same one startup runs, whatever the
  /// setting says, and said aloud where the indicator does not say it.
  Future<void> _checkNow() => whileBusy(context, _busy, () async {
    final outcome = await ref
        .read(appUpdateHostProvider)
        .checkNow(
          version: ref.read(appVersionProvider),
          onStatus: ref.read(updateStatusProvider.notifier).report,
        );
    if (!mounted) return;
    // How an update went is the indicator's to say while it is on; with it
    // off the page says it instead, or the download would be silent.
    final shown = ref.read(appSettingsProvider).updateIndicators;
    final words = switch (outcome) {
      UpdateOutcome.updated =>
        shown ? null : context.tr.settings.updateCompleted,
      UpdateOutcome.upToDate => context.tr.settings.upToDate,
      UpdateOutcome.unavailable => context.tr.settings.cannotUpdateItself,
      UpdateOutcome.failed => context.tr.settings.couldNotCheckForUpdates,
    };
    if (words != null) notify(context, words);
  });

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final automatic = scopeOf(ref, _app).resolve(SettingKeys.autoUpdate)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          tr.common.update,
          description: tr.settings.checkedWhenTheAppStarts,
        ),
        ScopedSwitch(
          setting: SettingKeys.autoUpdate,
          at: _app,
          title: tr.settings.automaticallyUpdate,
          subtitle: tr.settings.lookForANewerRelease,
        ),
        // What the indicators show is an update that never starts with the
        // automatic check off.
        EnabledRows(
          enabled: automatic,
          child: ScopedSwitch(
            setting: SettingKeys.updateIndicators,
            at: _app,
            title: tr.settings.updateIndicators,
            subtitle: tr.settings.showUpdateProgress,
          ),
        ),
        AddButtonRow(
          child: ValueListenableBuilder(
            valueListenable: _busy,
            builder: (context, busy, _) => OutlinedButton.icon(
              icon: busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: Text(tr.settings.checkNow),
              onPressed: busy ? null : _checkNow,
            ),
          ),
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
        SectionHeader(tr.settings.dangerZone),
        DestructiveButton(
          icon: Icons.delete_forever,
          label: context.tr.settings.deleteAllChats,
          confirmTitle: context.tr.settings.deleteAllChatsQuestion,
          confirmMessage: context.tr.settings.thisPermanentlyRemovesEveryChat,
          confirmOf: () async {
            final count = (await ref.read(chatListProvider.future)).length;
            return count == 0
                ? (message: tr.settings.thereAreNoChatsTo, confirmLabel: null)
                : (
                    message: tr.settings.thisPermanentlyRemovesNChats(n: count),
                    confirmLabel: tr.settings.deleteAll,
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
