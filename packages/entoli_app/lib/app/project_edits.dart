import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/work_folders.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";

class ProjectEdits {
  ProjectEdits(this._ref);

  final Ref _ref;

  /// Why [dir] grants nothing to [project]'s turns, or null where it
  /// grants; the chat workspaces are inside the project's, so that one
  /// stands for them all.
  FolderRefusal? refusal(String? project, String dir) {
    final config = _ref.read(appConfigProvider);
    return refuseFolder(
      config.fs,
      dir,
      dataDir: config.dataDir,
      home: _ref.read(shellProvider).machineHome,
      workspaces: [config.projectWorkspaceDir(project: project)],
    );
  }

  /// A folder from the platform's picker, never typed, added to
  /// [project]'s work folders: what refused it, or null where it was added
  /// or nothing was picked.
  Future<FolderRefusal?> addFolder(String? project) =>
      _pick(project, _ref.read(translationProvider).common.add, (picked) async {
        final settings = projectSettingsProvider(project);
        final dirs = _ref.read(settings).writableDirs;
        if (!dirs.contains(picked)) {
          await _ref.read(settings.notifier).setWritableDirs([...dirs, picked]);
        }
      });

  Future<FolderRefusal?> _pick(
    String? project,
    String confirmLabel,
    Future<void> Function(String picked) use,
  ) async {
    final picked = await _ref
        .read(filePickerProvider)
        .folder(confirmLabel: confirmLabel);
    if (picked == null) return null;
    if (refusal(project, picked) case final refused?) return refused;
    await use(picked);
    return null;
  }

  Future<void> removeFolder(String? project, String dir) {
    final settings = projectSettingsProvider(project);
    return _ref
        .read(settings.notifier)
        .setWritableDirs([..._ref.read(settings).writableDirs]..remove(dir));
  }

  /// A folder from the picker for a project's folder, refused by the test a
  /// work folder takes, handed to [use] where it was accepted.
  Future<FolderRefusal?> pickProjectFolder(
    String? project,
    Future<void> Function(String picked) use,
  ) => _pick(project, _ref.read(translationProvider).shell.choose, use);

  /// A folder from the picker made [project]'s folder, refused by the test
  /// a work folder takes.
  Future<FolderRefusal?> chooseProjectFolder(String? project) =>
      pickProjectFolder(
        project,
        (picked) => _ref
            .read(projectSettingsProvider(project).notifier)
            .setProjectFolder(picked),
      );

  Future<void> clearProjectFolder(String? project) => _ref
      .read(projectSettingsProvider(project).notifier)
      .setProjectFolder(null);
}

final projectEditsProvider = Provider(ProjectEdits.new);

String deleteProjectMessage(String project, int count, Translations tr) =>
    tr.shell.deleteProjectItsNChats(n: count, project: project);
