import "dart:io";

import "package:path/path.dart" as p;
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/file_picker.dart" show FileTypes;

import "backup_handoff.dart";

/// A phone, where `file_selector` implements no save dialog: the file is made
/// in a temporary directory, [send] hands it to another app, and the directory
/// goes once it has. Coming back in is the same chooser as everywhere else,
/// which that half of the plugin does have — hence extending rather than
/// implementing.
abstract class HandedOffBackup extends FileSelectorBackup {
  const HandedOffBackup();

  /// Hands the file at [path] on; false is the user dismissing it. The file is
  /// deleted as soon as this completes.
  Future<bool> send(String path);

  @override
  Future<bool> save(
    String name,
    Future<void> Function(String path) write, {
    required FileTypes types,
  }) async {
    final dir = await Directory.systemTemp.createTemp("entoli-out");
    try {
      final path = p.join(dir.path, name);
      await write(path);
      return await send(path);
    } finally {
      await dir.delete(recursive: true);
    }
  }
}

/// Android: a backup leaves the way a workspace file does, through the share
/// sheet. [_handoff] stages a copy of its own, since a `FileProvider` only
/// mints URIs under the paths it is configured with.
class SharedBackup extends HandedOffBackup {
  SharedBackup(this._handoff);

  final FileHandoff _handoff;

  @override
  Future<bool> send(String path) async {
    await _handoff.export([path]);
    return true;
  }
}
