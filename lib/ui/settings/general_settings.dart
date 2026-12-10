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
        context.tr("Appearance"),
        description: context.tr("How the app looks."),
      ),
      ScopedChoice(
        setting: SettingKeys.appTheme,
        at: _app,
        title: context.tr("Theme"),
        segmented: true,
        options: {
          for (final theme in AppTheme.values) theme: context.tr(theme.label),
        },
      ),
      ScopedChoice(
        setting: SettingKeys.language,
        at: _app,
        title: context.tr("App Language"),
        // A language is named in its own words; only "System" is not one.
        options: {
          for (final language in AppLanguage.values)
            language: context.tr(language.label),
        },
      ),
      // Discovery rather than decoration: the chips are the one place a
      // `/skill` or `@agent` is named before its trigger is typed.
      ScopedSwitch(
        setting: SettingKeys.showCommandChips,
        at: _app,
        title: context.tr("Show command chips in start page"),
        subtitle: context.tr(
          "Names the commands and agents a new chat can start with, "
          "under its question. Off, typing / or @ in the composer is "
          "what shows them.",
        ),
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
          context.tr("Omada"),
          description: context.tr(
            "Team chats: several named agents take part in a "
            "project's replies, alongside the main one.",
          ),
        ),
        ScopedSwitch(
          setting: SettingKeys.omadaByDefault,
          at: _app,
          title: context.tr("On by default for new projects"),
          subtitle: context.tr(
            "The new-project dialog starts with team chats switched on. "
            "Existing projects are untouched.",
          ),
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
          title: context.tr("Default round order"),
          values: const [AdvancedSetting(SettingKeys.omadaOrdering)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedChoice(
                setting: SettingKeys.omadaOrdering,
                at: at,
                title: context.tr("Default round order"),
                options: context.tr.labels(omadaOrderingLabels),
                unsetMeans: defaultOmadaOrdering,
              ),
              Footnote(context.tr(omadaOrderingDescriptions[ordering]!)),
            ],
          ),
        ),
        AdvancedRow(
          title: context.tr("Max generations per round"),
          values: const [AdvancedSetting(SettingKeys.omadaMaxGenerations)],
          at: at,
          ownReset: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedCount(
                setting: SettingKeys.omadaMaxGenerations,
                at: at,
                title: context.tr("Max generations per round"),
                stops: SettingKeys.omadaGenerationStops,
              ),
              Footnote(
                context.tr(
                  "How many waves of agent-to-agent work one round may run "
                  "before it stops for you — your message starts the round, "
                  "and a member handing off to another starts the next wave. "
                  "A project can set its own.",
                ),
              ),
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
          context.tr("Temporary chats"),
          description: context.tr(
            "Chats that are hidden and then deleted after a delay "
            "from when their TTL was enabled. A project or an individual "
            "chat can override this.",
          ),
        ),
        ScopedChoice(
          setting: SettingKeys.tempChatTtl,
          at: _app,
          title: context.tr("Delete chats after"),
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
    title: context.tr("Environment"),
    values: [const AdvancedSetting(SettingKeys.environment)],
    at: _app,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        SectionHeader(
          context.tr("Environment"),
          description: context.tr(
            "Passed to every command the agent runs. A command already "
            "running keeps what it started with.",
          ),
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
        context.tr("Advanced Settings"),
        description: context.tr(
          "Settings whose defaults suit almost everyone. Hidden, one you "
          "changed is still shown until you reset it.",
        ),
      ),
      ScopedSwitch(
        setting: SettingKeys.showAdvanced,
        at: _app,
        title: context.tr("Show"),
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
          context.tr("Update"),
          description: context.tr(
            "Checked when the app starts: if the latest release is "
            "newer than this build, that one is downloaded and put in its "
            "place.",
          ),
        ),
        ScopedSwitch(
          setting: SettingKeys.autoUpdate,
          at: _app,
          title: context.tr("Automatically update"),
          subtitle: context.tr(
            "Look for a newer release on startup and replace this build. "
            "Linux and macOS run it on the next launch; Windows installs "
            "it when the app quits, with the installer's usual prompt.",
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
        SectionHeader(tr("Danger Zone")),
        DestructiveButton(
          icon: Icons.delete_forever,
          label: context.tr("Delete all chats"),
          confirmTitle: context.tr("Delete all chats?"),
          confirmMessage: context.tr("This permanently removes every chat."),
          confirmOf: () async {
            final count = (await ref.read(chatListProvider.future)).length;
            return count == 0
                ? (
                    message: tr("There are no chats to delete."),
                    confirmLabel: null,
                  )
                : (
                    message: tr.count(
                      count,
                      "This permanently removes {n} chat, including their "
                          "workspaces. It cannot be undone.",
                      "This permanently removes {n} chats, including their "
                          "workspaces. It cannot be undone.",
                    ),
                    confirmLabel: tr("Delete all"),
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
