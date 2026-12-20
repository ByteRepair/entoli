import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/sandbox_grant.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/downloads/rootfs_downloads.dart";
import "../../app/devices/project.dart";
import "../../app/settings/confinement.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../widgets/catalog.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/section_header.dart";
import "../widgets/settings_warning_banner.dart";
import "permissions_section.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// The default project's: the tier every other project inherits before its
/// own, shown on the app's page beside what it governs.
const _defaultProject = ProjectAddress(null);

/// The Terminal category: where commands run, whether they are sandboxed,
/// the default project's rules, and the Linux catalog.
///
/// The one category advanced as a whole, the automatic setup having picked
/// its driver: listed while Advanced Settings is shown, while the Linux
/// picked is not the setup's (none on a phone whose setup failed, the
/// catalog being the way to install one), or while anything it sets in the
/// default project differs from the default.
class TerminalSettings extends SettingsCategoryPage {
  const TerminalSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.terminal;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("terminal.driver", _DriverSection()),
    SettingsSection("terminal.rules", _RulesSection()),
    _CatalogPart(),
  ];

  @override
  bool advancedDrawn(SettingReader reader) {
    if (reader.watch(showAdvancedProvider)) return true;
    final rootfs = reader.watch(appSettingsProvider.select((s) => s.rootfsId));
    final linux = reader.watch(linuxHostProvider);
    // The setup's pick is the first in a phone's catalog; a desktop has none.
    final setUp = linux.runsLinux ? linux.catalog.first.id : null;
    final defaultProject = scopeAt(reader, _defaultProject);
    return rootfs != setUp || _settings.any(defaultProject.offersReset);
  }
}

/// What Terminal sets in the default project.
const _settings = <Setting>[
  SettingKeys.sandbox,
  SettingKeys.permissions,
  SettingKeys.sandboxTemps,
  SettingKeys.sandboxCaches,
  SettingKeys.sandboxToolchains,
  SettingKeys.sandboxGit,
];

class _DriverSection extends StatelessWidget {
  const _DriverSection();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [TerminalSection(), SandboxStatusCard()],
  );
}

class _RulesSection extends StatelessWidget {
  const _RulesSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PermissionRulesSection(
        at: _defaultProject,
        description: context.tr.settings.standingRulesConsultedBeforeThe,
      ),
      const SandboxSettings(at: _defaultProject),
    ],
  );
}

/// The catalog, where this device could run a Linux with one installed.
class _CatalogPart extends SettingsSection {
  const _CatalogPart() : super("terminal.catalog", const _CatalogSection());

  @override
  bool supported(SettingReader reader) =>
      reader.watch(linuxHostProvider).runsLinux;
}

/// Where the agent's commands run: the host driver, or, where this build
/// ships proot or an emulator, a Linux installed from the catalog. The
/// picker offers only what is on disk: a choice that fails when it is used
/// rather than when it is made is worse than no choice at all.
class TerminalSection extends ConsumerWidget {
  const TerminalSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canRun = ref.watch(shellProvider.select((s) => s.canRunCommands));
    final linux = ref.watch(linuxHostProvider);
    // A phone with no Linux installed has nothing to run, but the catalog
    // below is the way one gets installed, so the section stays for it.
    if (!canRun && !linux.runsLinux) {
      return SectionHeader(
        context.tr.settings.driver,
        description: context.tr.settings.thisPlatformHasNoTerminal,
      );
    }
    final installed = ref.watch(installedRootfsProvider);
    final selected = ref.watch(appSettingsProvider.select((s) => s.rootfsId));
    final missingProot = linux is MissingProotLinux ? linux : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.settings.driver,
          description: linux.runsLinux
              ? context.tr.settings.driverDescriptionNote
              : context.tr.settings.driverDescription,
        ),
        // An APK built without proot looks exactly like the feature having
        // been removed. Only whoever built it can reach this, so the banner
        // names the two commands.
        if (missingProot != null)
          SettingsWarningBanner(
            icon: Icons.warning_amber_rounded,
            color: Theme.of(context).colorScheme.error,
            text: switch (missingProot.abi) {
              final abi? =>
                "This build has no proot in it for $abi. Run "
                    "tool/android/build.sh $abi and "
                    "tool/android/stage.sh, then build the APK again.",
              null =>
                "This build could not read the device's ABI, so it cannot "
                    "tell which proot to run.",
            },
          ),
        InstalledPicker(
          label: context.tr.settings.commandsRunOn,
          // A phone offers no shell of its own, so nothing picked is no
          // terminal rather than an entry. On a desktop it is the machine's
          // own shell, an answer.
          none: linux.hasHostShell ? context.tr.settings.host : null,
          options: {
            for (final rootfs in linux.catalog)
              if (linux.runsLinux && installed.contains(rootfs.id))
                rootfs.id: rootfs.name,
          },
          value: selected,
          onPick: (id) => guarded(
            context,
            () => ref.read(appSettingsProvider.notifier).setRootfs(id),
          ),
        ),
      ],
    );
  }
}

/// The one place the sandbox policy is shown: whether the picked driver can
/// enforce one, and whether the default project's switch lets it.
class SandboxStatusCard extends ConsumerWidget {
  const SandboxStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final confinement = ref.watch(pickedConfinementProvider);
    final enabled = scopeOf(ref, _defaultProject).resolve(SettingKeys.sandbox)!;
    final (icon, colour, text) = confinement.heldByOs
        ? (
            Icons.shield_outlined,
            scheme.primary,
            context.tr.settings.thePhoneHoldsEveryCommand,
          )
        : !confinement.enforcesSandbox
        ? (
            Icons.warning_amber_rounded,
            scheme.error,
            context.tr.settings.thisEnvironmentDoesNotSupport,
          )
        : !enabled
        ? (
            Icons.warning_amber_rounded,
            scheme.error,
            context.tr.settings.thisEnvironmentSupportsSandboxingBut,
          )
        : (
            Icons.shield_outlined,
            scheme.primary,
            context.tr.settings.sandboxingIsEnforced,
          );
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: ListTile(
        leading: Icon(icon, color: colour),
        title: Text(text),
      ),
    );
  }
}

/// The sandbox switch at [at], and a switch for each folder granted beside
/// the workspaces that nobody named, where [at] holds them: a chat holds
/// only the sandbox. The default project's are plain switches, the tier
/// every project inherits; a project's or a chat's inherit what is above
/// them until set. Nothing at all where the driver enforces no sandbox.
class SandboxSettings extends ConsumerWidget {
  const SandboxSettings({super.key, required this.at});

  final ScopeAddress at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(ref.watch(projectProvider(at.ref)).sandboxed)) {
      return const SizedBox.shrink();
    }
    final scope = scopeOf(ref, at);
    final base = scope is ProjectScope && scope.project == null;
    final sandboxed = scope.resolve(SettingKeys.sandbox)!;
    final chat = scope is ChatScope;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScopedSwitch(
          setting: SettingKeys.sandbox,
          at: at,
          title: context.tr.transcript.sandbox,
          subtitle: base
              ? context.tr.settings.commandsMayWriteOnlyTo
              : sandboxed
              ? null
              : chat
              ? context.tr.settings.offThisChatsCommandsWrite
              : context.tr.settings.offCommandsWriteWhereverYou,
        ),
        if (!chat)
          EnabledRows(
            enabled: sandboxed,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final grant in SandboxGrant.values)
                  ScopedSwitch(
                    setting: grant.setting,
                    at: at,
                    title: grant.title.said(context.tr),
                    subtitle: grant.description.said(context.tr),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _CatalogSection extends ConsumerWidget {
  const _CatalogSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        context.tr.settings.available,
        description: context.tr.settings.downloadedOnceAndKeptOutside,
      ),
      for (final rootfs in ref.watch(linuxHostProvider).catalog)
        RootfsTile(rootfs: rootfs),
    ],
  );
}

/// One distribution as a row: what it is, what it costs, and the single
/// button that applies to it — download, cancel, or delete.
class RootfsTile extends ConsumerWidget {
  const RootfsTile({super.key, required this.rootfs});

  final Rootfs rootfs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its own row only: a progress event names one distribution, and
    // watching the whole state would rebuild every tile for it.
    final progress = ref.watch(
      rootfsDownloadsProvider.select((s) => s.active[rootfs.id]),
    );
    final failure = ref.watch(
      rootfsDownloadsProvider.select((s) => s.failures[rootfs.id]),
    );
    final image = rootfs.imageFor(ref.watch(linuxHostProvider).imageKey);
    return CatalogTile(
      title: Text("${rootfs.name} ${rootfs.version}"),
      summary: image == null
          ? context.tr.settings.noBuildForThisDevice
          : context.tr.settings.archSizeToDownloadManager(
              arch: image.arch,
              manager: rootfs.packageManager,
              size: formatSize(image.bytes),
            ),
      failure: failure,
      progress: progress,
      trailing: _Action(rootfs: rootfs, downloading: progress != null),
    );
  }
}

/// Reads the installed set and the host itself, so a change to either
/// rebuilds the button rather than the row.
class _Action extends ConsumerWidget {
  const _Action({required this.rootfs, required this.downloading});

  final Rootfs rootfs;
  final bool downloading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.read(rootfsDownloadsProvider.notifier);
    return CatalogAction(
      downloading: downloading,
      installed: ref.watch(installedRootfsProvider).contains(rootfs.id),
      onCancel: () => downloads.cancel(rootfs.id),
      onDelete: () => guarded(context, () => downloads.delete(rootfs)),
      deleteTitle: context.tr.settings.deleteName(name: rootfs.name),
      // What it costs to agree depends on whether commands are running in
      // it.
      deleteMessage:
          ref.watch(appSettingsProvider.select((s) => s.rootfsId)) == rootfs.id
          ? context.tr.settings.everythingInstalledInItGoesWithItAnd
          : context.tr.settings.everythingInstalledInItGoesWithIt,
      // An architecture with no image is a row drawn dead rather than left
      // out, so the reader can see the distribution exists.
      onDownload: rootfs.imageFor(ref.watch(linuxHostProvider).imageKey) == null
          ? null
          : () => downloads.install(rootfs),
    );
  }
}
