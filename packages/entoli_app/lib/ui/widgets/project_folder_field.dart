import "package:flutter/material.dart";
import "package:entoli_core/model/work_folders.dart" show FolderRefusal;
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/translation.dart";
import "folder_section.dart";

/// The folder a project's work is in, which its turns are told of and may
/// write to. See "Project folder" in
/// `packages/entoli_app/lib/ui/settings/AGENTS.md`.
class ProjectFolderField extends StatelessWidget {
  const ProjectFolderField({
    super.key,
    required this.project,
    required this.folder,
    required this.onPick,
    required this.onRemove,
    this.inset = FolderSection.defaultInset,
  });

  /// The project the folder belongs to; null before a new one has a name.
  final String? project;

  final String? folder;
  final Future<FolderRefusal?> Function() onPick;
  final Future<void> Function() onRemove;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    return FolderSection(
      project: project,
      title: tr.shell.projectFolder,
      description: tr.shell.theFolderThisProjectsWork,
      empty: tr.shell.noFolderYet,
      folders: [?folder],
      pickLabel: folder == null ? tr.shell.chooseFolder : tr.shell.changeFolder,
      pickIcon: Icons.folder_open_outlined,
      onPick: onPick,
      onRemove: (_) => onRemove(),
      inset: inset,
    );
  }
}
