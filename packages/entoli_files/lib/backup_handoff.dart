import "package:file_selector/file_selector.dart";
import "package:entoli_core/model/backup_handoff.dart";
import "package:entoli_core/model/file_picker.dart" show FileTypes;

import "file_selector_picker.dart" show typeGroups;

/// A save dialog and a file chooser, through `file_selector`.
class FileSelectorBackup implements BackupHandoff {
  const FileSelectorBackup();

  @override
  Future<bool> save(
    String name,
    Future<void> Function(String path) write, {
    required FileTypes types,
  }) async {
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: typeGroups(types),
    );
    if (location == null) return false;
    await write(location.path);
    return true;
  }

  @override
  Future<String?> pick() async =>
      (await openFile(acceptedTypeGroups: typeGroups(backupFileTypes)))?.path;
}
