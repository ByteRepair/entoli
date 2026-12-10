import "dart:io";

import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/shell.dart" show isTildePath;
import "package:entoli_core/model/work_folders.dart" show FolderRefusal;
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../../app/project_edits.dart";
import "../../app/settings/confinement.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../chat/widgets/view_only_bar.dart" show DeviceNotice;
import "../memory/memory_page.dart";
import "../profile/profile_page.dart";
import "../settings/permissions_section.dart";
import "../settings/project_prompts_page.dart";
import "../settings/general_settings.dart" show OmadaRows;
import "../settings/scoped.dart";
import "../settings/terminal_settings.dart" show SandboxSettings;
import "../widgets/add_button_row.dart";
import "../widgets/destructive_button.dart";
import "../widgets/editable_row.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/temp_chat_ttl_field.dart";
import "../widgets/copyable_row.dart";
import "../widgets/opener_row.dart";

/// A project's settings: what it is, what its turns are told and may do,
/// its memory, its rounds and how long its chats live, and deleting it. A
/// paired device's project is read from there and written there, and is
/// read only while the device is away.
class ProjectSettingsPage extends ConsumerWidget {
  const ProjectSettingsPage({super.key, required this.project, this.device});

  final String project;

  /// The paired device the project is on, null for this one.
  final String? device;

  ProjectRef get _at => (device: device, project: project);
  bool get _remote => device != null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = _at;
    Widget page(Widget body) => Scaffold(
      appBar: PageBar(
        title: context.tr(ShellPhrase.projectSettingsTitle),
        subtitle: projectName(context.tr, project),
      ),
      body: body,
    );
    if (ref.watch(projectGoneProvider(at))) {
      return page(
        Center(child: Text(context.tr(ShellPhrase.thisProjectIsNoLonger))),
      );
    }
    if (!ref.watch(projectLoadedProvider(at))) {
      return page(const Center(child: CircularProgressIndicator()));
    }
    final frozen = ref.watch(projectFrozenProvider(at));
    final address = ProjectAddress(project, device: device);
    final builtIn = builtinProjectOf(project);
    final config = ref.watch(appConfigProvider);
    final settings = ref.watch(projectSettingsOf(at));
    final omada = builtIn?.omada ?? settings.omada;
    void setOmada(bool on) => guarded(
      context,
      () => ref.read(projectSettingsOf(at).notifier).setOmada(on),
    );
    final count = ref.watch(projectChatCountProvider(at));
    final tr = context.tr;
    final rows = <Widget>[
      CopyableRow(
        title: context.tr(ShellPhrase.projectName),
        value: project,
        said: context.tr(ShellPhrase.copiedProjectName),
      ),
      if (!_remote)
        CopyableRow(
          title: context.tr(ShellPhrase.path),
          value: config.projectDir(project: project),
          said: context.tr(ShellPhrase.copiedProjectPath),
        ),
      if (builtIn == null) _DescriptionRow(at: at),
      if (!_remote)
        OpenerRow(
          icon: Icons.folder_outlined,
          title: context.tr(ModelPhrase.workspace),
          subtitle: context.tr(ShellPhrase.browseFiles),
          onTap: () => openWorkspace(
            context,
            root: config.projectWorkspaceDir(project: project),
            title: context.tr(ShellPhrase.projectWorkspaceLabel),
          ),
        ),
      ListTile(
        leading: const Icon(Icons.chat_bubble_outline),
        title: Text(context.tr(ShellPhrase.chats)),
        subtitle: Text("$count"),
      ),
      const Divider(),
      SectionHeader(context.tr(ShellPhrase.whatItsTurnsAreTold)),
      if (!_remote &&
          (builtIn?.bundledInstructions == null ||
              builtIn?.includesUserInstructions == true))
        _InstructionsRow(project: project),
      for (final kind in CompletionKind.values)
        OpenerRow(
          icon: kind == CompletionKind.skill
              ? Icons.extension_outlined
              : Icons.smart_toy_outlined,
          title: context.tr(kind.label),
          label: switch (ref.watch(promptLibraryOf(at)).entries(kind).length) {
            0 => context.tr(CommonPhrase.none),
            final n => "$n",
          },
          onTap: () => openProjectPrompts(context, kind, address),
        ),
      const Divider(),
      SectionHeader(context.tr(ShellPhrase.commands)),
      ScopedEnvironment(setting: SettingKeys.environment, at: address),
      PermissionRulesSection(at: address),
      SandboxSettings(at: address),
      // A path on this machine, offered where its commands reach one: what
      // it tells the turn holds where nothing is confined, Windows included.
      if (!_remote &&
          ref
              .watch(shellProvider)
              .projectFolders(project: project)
              .offered) ...[
        const Divider(),
        _ProjectFolder(project: project),
      ],
      // Folders on this machine, granted to the host's sandbox: not a paired
      // device's, and not where nothing is confined.
      if (!_remote && ref.watch(sandboxSupportedProvider)) ...[
        const Divider(),
        _WorkFolders(project: project),
      ],
      if (builtIn == null) ...[
        const Divider(),
        SectionHeader(context.tr(CatalogPhrase.memory)),
        // A paired device's project answers to that device's switch, which
        // this one cannot read.
        EnabledRows(
          enabled:
              _remote ||
              ref.watch(appSettingsProvider.select((s) => s.autoMemory)),
          child: _MemoryChoice(at: at),
        ),
        OpenerRow(
          icon: Icons.psychology_outlined,
          title: context.tr(ShellPhrase.memories),
          subtitle: context.tr(ShellPhrase.browseAddPinDelete),
          onTap: () => openMemories(
            context,
            project: at,
            title: context.tr(ShellPhrase.projectMemories),
          ),
        ),
      ],
      const Divider(),
      SectionHeader(context.tr(ShellPhrase.rounds)),
      // A built-in's answer is its spec: the state shown, not offered. Off
      // stores nothing.
      ResettableSwitch(
        title: context.tr(SettingsPhrase.omada),
        subtitle: context.tr(ShellPhrase.severalNamedAgentsTakePartInA),
        value: omada,
        enabled: builtIn == null,
        onChanged: setOmada,
        reset: builtIn == null && omada
            ? Reset(
                title: context.tr(SettingsPhrase.omada),
                to: TheDefault(context.tr(ShellPhrase.off)),
                restore: () => setOmada(false),
                undo: () => setOmada(true),
              )
            : null,
      ),
      EnabledRows(
        enabled: omada,
        child: OmadaRows(at: address),
      ),
      // A turn is a turn in every project, built-ins included.
      ScopedCount(
        setting: SettingKeys.turnMaxSteps,
        at: address,
        title: context.tr(ShellPhrase.maxStepsPerTurn),
        stops: SettingKeys.turnStepStops,
        unsetMeans: SettingKeys.defaultTurnMaxSteps,
      ),
      const Divider(),
      SectionHeader(context.tr(ShellPhrase.temporaryChats)),
      TempChatTtlField(
        label: context.tr(ShellPhrase.deleteChatsAfter),
        value: settings.tempChatTtl,
        project: project,
        projectAt: address,
        // The notifier's, which a remote project's sends to its device.
        onChanged: (ttl) => guarded(
          context,
          () => ref.read(projectSettingsOf(at).notifier).setTempChatTtl(ttl),
        ),
      ),
      if (builtIn == null) ...[
        const Divider(),
        DestructiveButton(
          icon: Icons.delete,
          label: context.tr(ShellPhrase.deleteProject),
          confirmTitle: context.tr(ShellPhrase.deleteProjectQuestion),
          confirmMessage: deleteProjectMessage(project, count, context.tr),
          confirmOf: () async => (
            message: deleteProjectMessage(
              project,
              await ref.read(projectEditsProvider).chatCount(at),
              tr,
            ),
            confirmLabel: tr(CommonPhrase.delete),
          ),
          onConfirmed: () => _delete(context, ref),
        ),
      ],
    ];
    return page(
      ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (_remote)
            DeviceNotice(
              lives: ChatPhrase.thisProjectLivesOnDevice,
              deviceName:
                  ref.watch(syncPeersProvider.select((p) => p[device]?.name)) ??
                  context.tr(ShellPhrase.theDevice),
              online: !frozen,
            ),
          // What the device last said, readable and not written until it is
          // back. Row by row, so the list still scrolls.
          for (final row in rows) frozen ? AbsorbPointer(child: row) : row,
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final edits = ref.read(projectEditsProvider);
    final navigator = Navigator.of(context);
    if (device case final device?) {
      await guarded(context, () async {
        if (!await edits.deleteRemote(device, project)) {
          if (context.mounted) {
            say(context, context.tr(ShellPhrase.theProjectWasNotDeleted));
          }
          return;
        }
        navigator.popUntil((route) => route.isFirst);
      });
      return;
    }
    navigator.popUntil((route) => route.isFirst);
    await guarded(context, () => edits.delete(project));
  }
}

/// What the new-chat screen asks over the project's badge. Blank is an
/// answer of its own, the screen asking nothing; the reset is the way back
/// to the app's question.
class _DescriptionRow extends ConsumerWidget {
  const _DescriptionRow({required this.at});

  final ProjectRef at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final description = ref.watch(
      projectSettingsOf(at).select((s) => s.description),
    );
    final notifier = ref.read(projectSettingsOf(at).notifier);
    return PromptedRow(
      label: context.tr(CommonPhrase.description),
      shown:
          emptyChatQuestionFor(
            context.tr,
            at.project,
            description: description,
          ) ??
          context.tr(ShellPhrase.empty),
      initial: description ?? "",
      hint: context.tr(defaultEmptyChatQuestion),
      helper: context.tr(projectDescriptionHelp),
      minLines: 2,
      maxLines: 5,
      allowBlank: true,
      reset: description == null
          ? null
          : Reset(
              title: context.tr(CommonPhrase.description),
              to: NamedTarget(context.tr(ShellPhrase.theDefaultQuestion)),
              restore: () =>
                  guarded(context, () => notifier.setDescription(null)),
              undo: () =>
                  guarded(context, () => notifier.setDescription(description)),
            ),
      onSaved: notifier.setDescription,
    );
  }
}

/// The project's instructions, and whether there are any: looked at again
/// when the editor closes.
class _InstructionsRow extends ConsumerStatefulWidget {
  const _InstructionsRow({required this.project});

  final String project;

  @override
  ConsumerState<_InstructionsRow> createState() => _InstructionsRowState();
}

class _InstructionsRowState extends ConsumerState<_InstructionsRow> {
  late bool _set;

  @override
  void initState() {
    super.initState();
    _set = _isSet();
  }

  bool _isSet() => File(
    ref
        .read(appConfigProvider)
        .projectInstructionsFile(project: widget.project),
  ).existsSync();

  @override
  Widget build(BuildContext context) {
    return OpenerRow(
      icon: Icons.edit_outlined,
      title: context.tr(TranscriptPhrase.instructions),
      label: context.tr(_set ? ShellPhrase.set : ShellPhrase.notSet),
      onTap: () async {
        await openProfile(context, project: widget.project);
        if (mounted) setState(() => _set = _isSet());
      },
    );
  }
}

/// Which memories this project's chats keep: none, the default project's,
/// or its own.
class _MemoryChoice extends ConsumerWidget {
  const _MemoryChoice({required this.at});

  final ProjectRef at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(projectSettingsOf(at).select((s) => s.memory));
    final enabled = EnabledRows.of(context);
    // Shared stores nothing.
    void set(Tristate memory) => guarded(
      context,
      () => ref.read(projectSettingsOf(at).notifier).setMemory(memory),
    );
    return LabelledField(
      label: context.tr(ShellPhrase.projectMemory),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ResettableField(
            reset: value == Tristate.inherit
                ? null
                : Reset(
                    title: context.tr(ShellPhrase.projectMemory),
                    to: NamedTarget(context.tr(ShellPhrase.shared)),
                    restore: () => set(Tristate.inherit),
                    undo: () => set(value),
                  ),
            child: SegmentedButton<Tristate>(
              segments: [
                ButtonSegment(
                  value: Tristate.off,
                  label: Text(context.tr(CommonPhrase.off)),
                ),
                ButtonSegment(
                  value: Tristate.inherit,
                  label: Text(context.tr(ShellPhrase.shared)),
                  tooltip: context.tr(CommonPhrase.defaultLabel),
                ),
                ButtonSegment(
                  value: Tristate.on,
                  label: Text(context.tr(ShellPhrase.own)),
                ),
              ],
              selected: {value},
              onSelectionChanged: enabled
                  ? (picked) => set(picked.first)
                  : null,
            ),
          ),
          Footnote(
            padding: const EdgeInsets.only(top: 8),
            context.tr(switch (value) {
              _ when !enabled => ShellPhrase.keepMemoriesIsOffIn,
              Tristate.off => ShellPhrase.thisProjectsChatsHaveNo,
              Tristate.inherit => ShellPhrase.thisProjectsChatsShareThe,
              Tristate.on => ShellPhrase.thisProjectKeepsMemoriesOf,
            }),
          ),
        ],
      ),
    );
  }
}

/// The folder a project's work is in, which its turns are told of and may
/// write to. See "Project folder" in `lib/ui/settings/AGENTS.md`.
class _ProjectFolder extends ConsumerWidget {
  const _ProjectFolder({required this.project});

  final String project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = ref.watch(
      projectSettingsProvider(project).select((s) => s.projectFolder),
    );
    final edits = ref.read(projectEditsProvider);
    return _FolderSection(
      project: project,
      title: context.tr(ShellPhrase.projectFolder),
      description: context.tr(ShellPhrase.theFolderThisProjectsWork),
      empty: context.tr(ShellPhrase.noFolderYet),
      folders: [?folder],
      pickLabel: context.tr(
        folder == null ? ShellPhrase.chooseFolder : ShellPhrase.changeFolder,
      ),
      pickIcon: Icons.folder_open_outlined,
      onPick: () => edits.chooseProjectFolder(project),
      onRemove: (_) => edits.clearProjectFolder(project),
    );
  }
}

/// A project's work folders: the directories outside the workspaces its
/// turns may write to, granted up front. See "Work folders" in
/// `lib/ui/settings/AGENTS.md`.
class _WorkFolders extends ConsumerWidget {
  const _WorkFolders({required this.project});

  final String project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dirs = ref.watch(
      projectSettingsProvider(project).select((s) => s.writableDirs),
    );
    final edits = ref.read(projectEditsProvider);
    return _FolderSection(
      project: project,
      title: context.tr(ShellPhrase.workFolders),
      description: context.tr(ShellPhrase.foldersOutsideTheWorkspaceThat),
      empty: context.tr(ShellPhrase.noFoldersYet),
      folders: dirs,
      pickLabel: context.tr(ShellPhrase.addFolder),
      pickIcon: Icons.create_new_folder_outlined,
      onPick: () => edits.addFolder(project),
      onRemove: (dir) => edits.removeFolder(project, dir),
    );
  }
}

/// Folders from the platform's picker, under a header: each removable, and
/// one the turn would not be granted said so rather than left looking live.
class _FolderSection extends ConsumerWidget {
  const _FolderSection({
    required this.project,
    required this.title,
    required this.description,
    required this.empty,
    required this.folders,
    required this.pickLabel,
    required this.pickIcon,
    required this.onPick,
    required this.onRemove,
  });

  final String project;
  final String title;
  final String description;
  final String empty;
  final List<String> folders;
  final String pickLabel;
  final IconData pickIcon;
  final Future<FolderRefusal?> Function() onPick;
  final Future<void> Function(String folder) onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edits = ref.read(projectEditsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title, description: description),
        if (folders.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: mutedParagraph(context, empty),
          ),
        for (final folder in folders)
          EditableRow(
            title: folder,
            // A `~` path is the turn's to resolve.
            subtitle: isTildePath(folder)
                ? null
                : context.tr.maybe(edits.refusal(project, folder)?.row),
            removeLabel: context.tr(ShellPhrase.removeFolder, {
              "folder": folder,
            }),
            onRemove: () => guarded(context, () => onRemove(folder)),
          ),
        AddButtonRow(
          child: OutlinedButton.icon(
            icon: Icon(pickIcon),
            label: Text(pickLabel),
            onPressed: () => guarded(context, () async {
              final refused = await onPick();
              if (refused != null && context.mounted) {
                say(context, context.tr(refused.message));
              }
            }),
          ),
        ),
      ],
    );
  }
}
