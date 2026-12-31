import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";
import "package:entoli_core/view/widgets/anchor.dart" show Anchor;

import "../../app/devices/device.dart" show Access;
import "../../app/devices/project.dart";
import "../../app/project_edits.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../anchor_ids.dart"
    show deleteProjectAnchor, dialogConfirmAnchor, projectSettingsPanelAnchor;
import "../chat/widgets/view_only_bar.dart" show DeviceNotice;
import "../memory/memory_page.dart";
import "../profile/profile_page.dart";
import "../settings/permissions_section.dart";
import "../settings/project_prompts_page.dart";
import "../settings/general_settings.dart" show OmadaRows;
import "../settings/llm_settings.dart" show MaxStepsRow;
import "../settings/scoped.dart";
import "../settings/terminal_settings.dart" show SandboxSettings;
import "../widgets/destructive_button.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/folder_section.dart";
import "../widgets/project_folder_field.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/temp_chat_ttl_field.dart";
import "../widgets/tristate_choice.dart";
import "../widgets/copyable_row.dart";
import "../mcp/mcp_servers_section.dart";
import "../widgets/opener_row.dart";

/// A project's settings. A paired device's project is read and written there;
/// while the device is away it is read only, or the settings the two share
/// alone.
class ProjectSettingsPage extends ConsumerWidget {
  const ProjectSettingsPage({super.key, required this.project, this.device});

  final String project;

  /// The paired device the project is on, null for this one.
  final String? device;

  ProjectRef get _at => (device: device, project: project);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final at = _at;
    Widget page(Widget body) => Scaffold(
      appBar: PageBar(
        title: tr.shell.projectSettingsTitle,
        subtitle: projectName(tr, project),
      ),
      body: Anchor(id: projectSettingsPanelAnchor, child: body),
    );
    final on = ref.watch(projectProvider(at));
    if (ref.watch(on.gone)) {
      return page(Center(child: Text(tr.shell.thisProjectIsNoLonger)));
    }
    if (!ref.watch(on.loaded)) {
      return page(const Center(child: CircularProgressIndicator()));
    }
    final access = ref.watch(on.access);
    final sharedOnly = access == Access.sharedOnly;
    // Its device's replica, or the copy kept here while that device is away:
    // the rows read and write where its settings live.
    final settingsAt = ref.read(on.settings.notifier).address;
    final address = ProjectAddress(
      settingsAt.project,
      origin: settingsAt.origin,
    );
    final builtIn = builtinProjectOf(project);
    final config = ref.watch(appConfigProvider);
    final settings = ref.watch(on.settings);
    final omada = omadaFor(project, projectOmada: settings.omada);
    void setOmada(bool value) =>
        guarded(context, () => ref.read(on.settings.notifier).setOmada(value));
    final count = ref.watch(on.chatCount);
    final rows = <Widget>[
      CopyableRow(
        title: tr.shell.projectName,
        value: project,
        said: tr.shell.copiedProjectName,
      ),
      if (on.filesHere)
        CopyableRow(
          title: tr.shell.path,
          value: config.projectDir(project: project),
          said: tr.shell.copiedProjectPath,
        ),
      if (builtIn == null) _DescriptionRow(project: on),
      if (on.filesHere)
        OpenerRow(
          icon: Icons.folder_outlined,
          title: tr.model.workspace,
          subtitle: tr.shell.browseFiles,
          onTap: () => openWorkspace(
            context,
            root: config.projectWorkspaceDir(project: project),
            title: tr.shell.projectWorkspaceLabel,
          ),
        ),
      ListTile(
        leading: const Icon(Icons.chat_bubble_outline),
        title: Text(tr.shell.chats),
        subtitle: Text("$count"),
      ),
      const Divider(),
      if (!sharedOnly) SectionHeader(tr.shell.whatItsTurnsAreTold),
      if (on.filesHere &&
          (builtIn?.bundledInstructions == null ||
              builtIn?.includesUserInstructions == true))
        _InstructionsRow(project: project),
      for (final kind
          in sharedOnly ? const <CompletionKind>[] : CompletionKind.values)
        OpenerRow(
          icon: kind == CompletionKind.skill
              ? Icons.extension_outlined
              : Icons.smart_toy_outlined,
          title: kind.label.said(tr),
          label: switch (ref.watch(on.library).entries(kind).length) {
            0 => tr.common.none,
            final n => "$n",
          },
          onTap: () => openProjectPrompts(context, kind, address),
        ),
      // Its servers are this machine's, like the commands they run.
      if (on.filesHere &&
          !sharedOnly &&
          !(builtIn?.disabled.contains(AgentCapability.mcp) ?? false))
        OpenerRow(
          icon: Icons.dns_outlined,
          title: tr.catalog.mcpServers,
          label: switch (scopeOf(
            ref,
            address,
          ).own(SettingKeys.mcpServers)?.length) {
            null => tr.common.none,
            0 => tr.common.none,
            final n => "$n",
          },
          onTap: () => openProjectMcp(context, address),
        ),
      if (!sharedOnly) ...[
        const Divider(),
        SectionHeader(tr.shell.commands),
        // The environment is a program's on this machine: it never leaves
        // it, so a paired device's page does not draw it.
        if (device == null)
          ScopedEnvironment(setting: SettingKeys.environment, at: address),
        PermissionRulesSection(at: address),
        SandboxSettings(at: address),
      ],
      // A path on this machine, offered where its commands reach one: what
      // it tells the turn holds where nothing is confined, Windows included.
      if (on.filesHere &&
          ref
              .watch(shellProvider)
              .projectFolders(project: project)
              .offered) ...[
        const Divider(),
        _ProjectFolder(project: project),
      ],
      // Folders on this machine, granted to the host's sandbox: not a paired
      // device's, and not where nothing is confined.
      if (on.filesHere && ref.watch(on.sandboxed)) ...[
        const Divider(),
        _WorkFolders(project: project),
      ],
      if (builtIn == null) ...[
        const Divider(),
        SectionHeader(tr.catalog.memory),
        EnabledRows(
          enabled: ref.watch(on.keepsMemories),
          child: _MemoryChoice(project: on),
        ),
        if (!sharedOnly && ref.watch(on.hasMemories))
          OpenerRow(
            icon: Icons.psychology_outlined,
            title: tr.shell.memories,
            subtitle: tr.shell.browseAddPinDelete,
            onTap: () => openMemories(
              context,
              project: at,
              title: tr.shell.projectMemories,
            ),
          ),
      ],
      if (!sharedOnly || builtIn == null) const Divider(),
      SectionHeader(tr.shell.rounds),
      // A built-in's answer is its spec: the state shown, not offered. Off
      // stores nothing.
      ResettableSwitch(
        title: tr.settings.omada,
        subtitle: tr.shell.severalNamedAgentsTakePartInA,
        value: omada,
        enabled: builtIn == null,
        onChanged: setOmada,
        reset: builtIn == null && omada
            ? Reset(
                title: tr.settings.omada,
                to: TheDefault(tr.shell.off),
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
      MaxStepsRow(at: address),
      const Divider(),
      SectionHeader(tr.shell.temporaryChats),
      TempChatTtlField(
        label: tr.shell.deleteChatsAfter,
        value: settings.tempChatTtl,
        project: project,
        at: address,
        // The notifier's, which a remote project's sends to its device.
        onChanged: (ttl) => guarded(
          context,
          () => ref.read(on.settings.notifier).setTempChatTtl(ttl),
        ),
      ),
      if (builtIn == null && !sharedOnly) ...[
        const Divider(),
        Anchor(
          id: deleteProjectAnchor,
          radius: Corners.control,
          child: DestructiveButton(
            icon: Icons.delete,
            label: tr.shell.deleteProject,
            confirmTitle: tr.shell.deleteProjectQuestion,
            confirmMessage: deleteProjectMessage(project, count, tr),
            confirmOf: () async => (
              message: deleteProjectMessage(project, await on.countChats(), tr),
              confirmLabel: tr.common.delete,
            ),
            confirmAnchor: dialogConfirmAnchor,
            onConfirmed: () => _delete(context, on),
          ),
        ),
      ],
    ];
    return page(
      // Laid out whole rather than lazily, so a row below the fold can be
      // scrolled to.
      SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ref.watch(on.device.name) case final name?)
              DeviceNotice(
                lives: tr.chat.thisProjectLivesOnDevice(device: name),
                deviceName: name,
                access: access,
              ),
            // What the device last said, readable and not written until it is
            // back; row by row, so the list still scrolls.
            for (final row in rows)
              access == Access.readOnly ? AbsorbPointer(child: row) : row,
          ],
        ),
      ),
    );
  }

  /// A project here is off the screen before it goes; a paired device's only
  /// once that device says it went.
  Future<void> _delete(BuildContext context, Project project) async {
    final navigator = Navigator.of(context);
    void leave() => navigator.popUntil((route) => route.isFirst);
    if (project.filesHere) leave();
    await guarded(context, () async {
      if (await project.delete()) {
        if (!project.filesHere) leave();
      } else if (context.mounted) {
        say(context, context.tr.shell.theProjectWasNotDeleted);
      }
    });
  }
}

/// What the new-chat screen asks over the project's badge: blank asks nothing,
/// and the reset is the way back to the app's question.
class _DescriptionRow extends ConsumerWidget {
  const _DescriptionRow({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final description = ref.watch(
      project.settings.select((s) => s.description),
    );
    final notifier = ref.read(project.settings.notifier);
    return PromptedRow(
      label: context.tr.common.description,
      shown:
          emptyChatQuestionFor(
            context.tr,
            project.at.project,
            description: description,
          ) ??
          context.tr.shell.empty,
      initial: description ?? "",
      hint: defaultEmptyChatQuestion.said(context.tr),
      helper: projectDescriptionHelp.said(context.tr),
      minLines: 2,
      maxLines: 5,
      allowBlank: true,
      reset: description == null
          ? null
          : Reset(
              title: context.tr.common.description,
              to: NamedTarget(context.tr.shell.theDefaultQuestion),
              restore: () =>
                  guarded(context, () => notifier.setDescription(null)),
              undo: () =>
                  guarded(context, () => notifier.setDescription(description)),
            ),
      onSaved: notifier.setDescription,
    );
  }
}

/// The project's instructions, and whether there are any.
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
      title: context.tr.transcript.instructions,
      label: _set ? context.tr.shell.set : context.tr.shell.notSet,
      onTap: () async {
        await openProfile(context, project: widget.project);
        if (mounted) setState(() => _set = _isSet());
      },
    );
  }
}

class _MemoryChoice extends ConsumerWidget {
  const _MemoryChoice({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(project.settings.select((s) => s.memory));
    final enabled = EnabledRows.of(context);
    return TristateChoice(
      label: context.tr.shell.projectMemory,
      value: value,
      unset: context.tr.shell.shared,
      on: context.tr.shell.own,
      note: switch (value) {
        _ when !enabled => context.tr.shell.keepMemoriesIsOffIn,
        Tristate.off => context.tr.shell.thisProjectsChatsHaveNo,
        Tristate.inherit => context.tr.shell.thisProjectsChatsShareThe,
        Tristate.on => context.tr.shell.thisProjectKeepsMemoriesOf,
      },
      // Shared stores nothing.
      onChanged: (memory) => guarded(
        context,
        () => ref.read(project.settings.notifier).setMemory(memory),
      ),
    );
  }
}

class _ProjectFolder extends ConsumerWidget {
  const _ProjectFolder({required this.project});

  final String project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = ref.watch(
      projectSettingsProvider(project).select((s) => s.projectFolder),
    );
    final edits = ref.read(projectEditsProvider);
    return ProjectFolderField(
      project: project,
      folder: folder,
      onPick: () => edits.chooseProjectFolder(project),
      onRemove: () => edits.clearProjectFolder(project),
    );
  }
}

/// A project's work folders: the directories outside the workspaces its
/// turns may write to, granted up front. See "Work folders" in
/// `packages/entoli_app/lib/ui/settings/AGENTS.md`.
class _WorkFolders extends ConsumerWidget {
  const _WorkFolders({required this.project});

  final String project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dirs = ref.watch(
      projectSettingsProvider(project).select((s) => s.writableDirs),
    );
    final edits = ref.read(projectEditsProvider);
    return FolderSection(
      project: project,
      title: context.tr.shell.workFolders,
      description: context.tr.shell.foldersOutsideTheWorkspaceThat,
      empty: context.tr.shell.noFoldersYet,
      folders: dirs,
      pickLabel: context.tr.shell.addFolder,
      pickIcon: Icons.create_new_folder_outlined,
      onPick: () => edits.addFolder(project),
      onRemove: (dir) => edits.removeFolder(project, dir),
    );
  }
}
