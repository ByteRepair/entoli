import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/work_folders.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/phrases.dart";
import "../data/sync/sync_hub.dart" show RemoteChatEntry;
import "../providers.dart";
import "selection.dart";

/// What a project's settings page does beyond its settings: count and
/// delete the project, here or on a paired device, and grant it work
/// folders and its project folder.
class ProjectEdits {
  ProjectEdits(this._ref);

  final Ref _ref;

  /// How many chats [at] holds, counted once the list is read rather than
  /// from what was last drawn.
  Future<int> chatCount(ProjectRef at) async => switch (at.device) {
    final device? => _remoteIn(
      device,
      at.project,
      _ref.read(remoteChatsProvider),
    ),
    null => _localIn(at.project, await _ref.read(chatListProvider.future)),
  };

  /// Deletes [project], its chats and its shared workspace, and lets go of
  /// every reference to it: the selection, the assistant's project and the
  /// linked instruction files.
  Future<void> delete(String project) async {
    await _ref.read(chatRepositoryProvider).deleteProject(project);
    _ref.read(selectedProjectProvider.notifier).switchTo(localProject(null));
    // Left written down, the next save would write it back, and a project
    // made again under the name would pick it up.
    if (_ref.read(appSettingsProvider).assistantProject == project) {
      await _ref.read(appSettingsProvider.notifier).setAssistantProject(null);
    }
    await _ref
        .read(linkedInstructionsStoreProvider)
        .update((l) => l.withoutProject(project));
    _ref.invalidate(projectListProvider);
    _ref.invalidate(chatListProvider);
  }

  /// Deletes [project] on [device], and waits for it to say so; false where
  /// it did not. Gone, the device's default project is selected.
  Future<bool> deleteRemote(String device, String project) async {
    if (!await _ref
        .read(syncHubProvider)
        .deleteRemoteProject(device, project)) {
      return false;
    }
    _ref.read(selectedProjectProvider.notifier).switchTo((
      device: device,
      project: null,
    ));
    return true;
  }

  /// Why [dir] grants nothing to [project]'s turns, or null where it
  /// grants. The chat workspaces are inside the project's, so that one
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
  Future<FolderRefusal?> addFolder(String? project) => _pick(
    project,
    _ref.read(translationProvider)(CommonPhrase.add),
    (picked) async {
      final settings = projectSettingsProvider(project);
      final dirs = _ref.read(settings).writableDirs;
      if (!dirs.contains(picked)) {
        await _ref.read(settings.notifier).setWritableDirs([...dirs, picked]);
      }
    },
  );

  /// A folder from the picker handed to [use] unless [refusal] refuses it:
  /// what refused it, or null where it was used or nothing was picked.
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

  /// A folder from the picker made [project]'s folder, refused by the test
  /// a work folder takes.
  Future<FolderRefusal?> chooseProjectFolder(String? project) => _pick(
    project,
    _ref.read(translationProvider)(ShellPhrase.choose),
    _ref.read(projectSettingsProvider(project).notifier).setProjectFolder,
  );

  Future<void> clearProjectFolder(String? project) => _ref
      .read(projectSettingsProvider(project).notifier)
      .setProjectFolder(null);
}

final projectEditsProvider = Provider(ProjectEdits.new);

/// How many chats [at] holds, as the lists stand: what a page draws, where
/// [ProjectEdits.chatCount] is the count a confirm reads.
final projectChatCountProvider = Provider.autoDispose.family<int, ProjectRef>(
  (ref, at) => switch (at.device) {
    final device? => ref.watch(
      remoteChatsProvider.select(
        (chats) => _remoteIn(device, at.project, chats),
      ),
    ),
    null => ref.watch(
      chatListProvider.select(
        (chats) => _localIn(at.project, chats.value ?? const []),
      ),
    ),
  },
);

int _remoteIn(String device, String? project, List<RemoteChatEntry> chats) =>
    chats
        .where((c) => c.deviceId == device && c.state.project == project)
        .length;

int _localIn(String? project, List<ChatState> chats) =>
    chats.where((c) => c.project == project).length;

/// What deleting [project] with its [count] chats asks.
String deleteProjectMessage(String project, int count, Translation tr) =>
    tr.count(
      count,
      ShellPhrase.deleteProjectItsNChat,
      ShellPhrase.deleteProjectItsNChats,
      {"project": project},
    );
