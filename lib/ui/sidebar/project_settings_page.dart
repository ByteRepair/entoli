import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/shell.dart" show isTildePath;
import "package:entoli_core/model/work_folders.dart" show FolderRefusal;
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../../app/devices/device.dart";
import "../../app/devices/project.dart";
import "../../app/project_edits.dart";
import "../../app/settings/confinement.dart";
import "../../app/settings/scope.dart";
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = _at;
    Widget page(Widget body) => Scaffold(
      appBar: PageBar(
        title: "Project Settings",
        subtitle: projectLabel(project),
      ),
      body: body,
    );
    final on = ref.watch(projectProvider(at));
    if (ref.watch(on.gone)) {
      return page(
        const Center(child: Text("This project is no longer on that device.")),
      );
    }
    if (!ref.watch(on.loaded)) {
      return page(const Center(child: CircularProgressIndicator()));
    }
    final frozen = !ref.watch(on.device.online);
    final address = ProjectAddress(project, device: device);
    final builtIn = builtinProjectOf(project);
    final config = ref.watch(appConfigProvider);
    final settings = ref.watch(on.settings);
    final omada = builtIn?.omada ?? settings.omada;
    void setOmada(bool value) =>
        guarded(context, () => ref.read(on.settings.notifier).setOmada(value));
    final count = ref.watch(on.chatCount);
    final rows = <Widget>[
      CopyableRow(
        title: "Project name",
        value: project,
        said: "Copied project name",
      ),
      if (on.filesHere)
        CopyableRow(
          title: "Path",
          value: config.projectDir(project: project),
          said: "Copied project path",
        ),
      if (builtIn == null) _DescriptionRow(project: on),
      if (on.filesHere)
        OpenerRow(
          icon: Icons.folder_outlined,
          title: "Workspace",
          subtitle: "Browse files",
          onTap: () => openWorkspace(
            context,
            root: config.projectWorkspaceDir(project: project),
            title: "Project workspace",
          ),
        ),
      ListTile(
        leading: const Icon(Icons.chat_bubble_outline),
        title: const Text("Chats"),
        subtitle: Text("$count"),
      ),
      const Divider(),
      const SectionHeader("What its turns are told"),
      if (on.filesHere &&
          (builtIn?.bundledInstructions == null ||
              builtIn?.includesUserInstructions == true))
        _InstructionsRow(project: project),
      for (final kind in CompletionKind.values)
        OpenerRow(
          icon: kind == CompletionKind.skill
              ? Icons.extension_outlined
              : Icons.smart_toy_outlined,
          title: kind.label,
          label: switch (ref.watch(on.library).entries(kind).length) {
            0 => "None",
            final n => "$n",
          },
          onTap: () => openProjectPrompts(context, kind, address),
        ),
      const Divider(),
      const SectionHeader("Commands"),
      ScopedEnvironment(setting: SettingKeys.environment, at: address),
      PermissionRulesSection(at: address),
      SandboxSettings(at: address),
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
      if (on.filesHere && ref.watch(sandboxSupportedProvider)) ...[
        const Divider(),
        _WorkFolders(project: project),
      ],
      if (builtIn == null) ...[
        const Divider(),
        const SectionHeader("Memory"),
        EnabledRows(
          enabled: ref.watch(on.keepsMemories),
          child: _MemoryChoice(project: on),
        ),
        OpenerRow(
          icon: Icons.psychology_outlined,
          title: "Memories",
          subtitle: "Browse, add, pin, delete",
          onTap: () =>
              openMemories(context, project: at, title: "Project memories"),
        ),
      ],
      const Divider(),
      const SectionHeader("Rounds"),
      // A built-in's answer is its spec: the state shown, not offered. Off
      // stores nothing.
      ResettableSwitch(
        title: "Omada",
        subtitle:
            "Several named agents take part in a chat's replies, alongside "
            "the main one.",
        value: omada,
        enabled: builtIn == null,
        onChanged: setOmada,
        reset: builtIn == null && omada
            ? Reset(
                title: "Omada",
                to: const TheDefault("off"),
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
        title: "Max steps per turn",
        stops: SettingKeys.turnStepStops,
        unsetMeans: SettingKeys.defaultTurnMaxSteps,
      ),
      const Divider(),
      const SectionHeader("Temporary chats"),
      TempChatTtlField(
        label: "Delete chats after",
        value: settings.tempChatTtl,
        project: project,
        projectAt: address,
        // The notifier's, which a remote project's sends to its device.
        onChanged: (ttl) => guarded(
          context,
          () => ref.read(on.settings.notifier).setTempChatTtl(ttl),
        ),
      ),
      if (builtIn == null) ...[
        const Divider(),
        DestructiveButton(
          icon: Icons.delete,
          label: "Delete Project",
          confirmTitle: "Delete project?",
          confirmMessage: deleteProjectMessage(project, count),
          confirmOf: () async => (
            message: deleteProjectMessage(project, await on.countChats()),
            confirmLabel: "Delete",
          ),
          onConfirmed: () => _delete(context, on),
        ),
      ],
    ];
    return page(
      ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (on.device case final PeerDevice device)
            DeviceNotice(
              what: "project",
              deviceName: ref.watch(device.name) ?? "The device",
              online: !frozen,
            ),
          // What the device last said, readable and not written until it is
          // back. Row by row, so the list still scrolls.
          for (final row in rows) frozen ? AbsorbPointer(child: row) : row,
        ],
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
        say(context, "The project was not deleted there.");
      }
    });
  }
}

/// What the new-chat screen asks over the project's badge. Blank is an
/// answer of its own, the screen asking nothing; the reset is the way back
/// to the app's question.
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
      label: "Description",
      shown:
          emptyChatQuestionFor(project.at.project, description: description) ??
          "Empty",
      initial: description ?? "",
      hint: defaultEmptyChatQuestion,
      helper: projectDescriptionHelp,
      minLines: 2,
      maxLines: 5,
      allowBlank: true,
      reset: description == null
          ? null
          : Reset(
              title: "Description",
              to: const NamedTarget("the default question"),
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
      title: "Instructions",
      label: _set ? "Set" : "Not set",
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
  const _MemoryChoice({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(project.settings.select((s) => s.memory));
    final enabled = EnabledRows.of(context);
    // Shared stores nothing.
    void set(Tristate memory) => guarded(
      context,
      () => ref.read(project.settings.notifier).setMemory(memory),
    );
    return LabelledField(
      label: "Project memory",
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ResettableField(
            reset: value == Tristate.inherit
                ? null
                : Reset(
                    title: "Project memory",
                    to: const NamedTarget("Shared"),
                    restore: () => set(Tristate.inherit),
                    undo: () => set(value),
                  ),
            child: SegmentedButton<Tristate>(
              segments: const [
                ButtonSegment(value: Tristate.off, label: Text("Off")),
                ButtonSegment(
                  value: Tristate.inherit,
                  label: Text("Shared"),
                  tooltip: "Default",
                ),
                ButtonSegment(value: Tristate.on, label: Text("Own")),
              ],
              selected: {value},
              onSelectionChanged: enabled
                  ? (picked) => set(picked.first)
                  : null,
            ),
          ),
          Footnote(padding: const EdgeInsets.only(top: 8), switch (value) {
            _ when !enabled => "Keep memories is off in Settings > Memory.",
            Tristate.off => "This project's chats have no memory.",
            Tristate.inherit =>
              "This project's chats share the default project's memories.",
            Tristate.on => "This project keeps memories of its own.",
          }),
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
      title: "Project folder",
      description:
          "The folder this project's work is in. Chats work on a git "
          "repository in a worktree of their own, removed with the chat, "
          "unless asked to work in it directly.",
      empty: "No folder yet.",
      folders: [?folder],
      pickLabel: folder == null ? "Choose Folder…" : "Change Folder…",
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
      title: "Work folders",
      description:
          "Folders outside the workspace that this project's commands "
          "may write to, with nothing to approve.",
      empty: "No folders yet.",
      folders: dirs,
      pickLabel: "Add Folder…",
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
                : edits.refusal(project, folder)?.row,
            removeLabel: "Remove $folder",
            onRemove: () => guarded(context, () => onRemove(folder)),
          ),
        AddButtonRow(
          child: OutlinedButton.icon(
            icon: Icon(pickIcon),
            label: Text(pickLabel),
            onPressed: () => guarded(context, () async {
              final refused = await onPick();
              if (refused != null && context.mounted) {
                say(context, refused.message);
              }
            }),
          ),
        ),
      ],
    );
  }
}
