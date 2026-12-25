import "dart:typed_data";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "chat_store.dart" show resourceName;
import "models.dart";

/// The files a composer draft holds, under one directory: a chat's `draft/`,
/// or the new-chat screen's own.
class DraftFiles {
  DraftFiles(this._fs, this._dir);

  final FileSystem _fs;
  final String _dir;

  /// Store [bytes] under a name made from [filename] and answer that name.
  Future<String> save(String filename, Uint8List bytes) async {
    await _fs.directory(_dir).create(recursive: true);
    final resource = resourceName(filename);
    await _fs.file(p.join(_dir, resource)).writeAsBytes(bytes);
    return resource;
  }

  /// What [file] names, or null where it is gone.
  Future<Attachment?> read(DraftFile file) async {
    final stored = _fs.file(p.join(_dir, p.basename(file.resource)));
    if (!stored.existsSync()) return null;
    return Attachment(
      filename: file.filename,
      mimeType: file.mimeType,
      bytes: await stored.readAsBytes(),
    );
  }

  /// Remove what [file] names, where it is still there.
  Future<void> delete(DraftFile file) async {
    final stored = _fs.file(p.join(_dir, p.basename(file.resource)));
    if (stored.existsSync()) await stored.delete();
  }
}
