import "dart:typed_data";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "chat_store.dart" show resourceName;
import "log.dart" show logFailure;
import "models.dart";

/// The files a composer draft holds, under one directory: a chat's `draft/`,
/// or the new-chat screen's own.
class DraftFiles {
  DraftFiles(this._fs, this._dir);

  final FileSystem _fs;
  final String _dir;

  /// Store [bytes] under a name made from [filename] and answer that name.
  Future<String> save(String filename, Uint8List bytes) async {
    final dir = _fs.directory(_dir);
    if (!dir.existsSync()) await dir.create(recursive: true);
    final resource = resourceName(filename);
    await _fs.file(p.join(_dir, resource)).writeAsBytes(bytes);
    return resource;
  }

  /// The bytes stored under [resource], or null where it is gone.
  Future<Uint8List?> readResource(String resource) async {
    final stored = _fs.file(p.join(_dir, p.basename(resource)));
    return stored.existsSync() ? stored.readAsBytes() : null;
  }

  /// Remove what [resource] names, where it is still there.
  Future<void> deleteResource(String resource) async {
    final stored = _fs.file(p.join(_dir, p.basename(resource)));
    if (stored.existsSync()) await stored.delete();
  }

  /// What [file] names, or null where it is gone.
  Future<Attachment?> read(DraftFile file) async {
    final bytes = await readResource(file.resource);
    if (bytes == null) return null;
    return Attachment(
      filename: file.filename,
      mimeType: file.mimeType,
      bytes: bytes,
    );
  }

  /// Remove what [file] names, where it is still there.
  Future<void> delete(DraftFile file) => deleteResource(file.resource);
}

/// [attachment] as the [DraftFile] stored under [resource].
DraftFile draftFileOf(Attachment attachment, String resource) => DraftFile(
  resource: resource,
  filename: attachment.filename,
  mimeType: attachment.mimeType,
);

/// The files in [old] that [kept] no longer names.
List<DraftFile> draftFilesReplaced(List<DraftFile> old, Set<String> kept) => [
  for (final f in old)
    if (!kept.contains(f.resource)) f,
];

/// Remove each of [files] with [remove], logging a failure and carrying on.
Future<void> dropDraftFiles(
  Iterable<DraftFile> files,
  Future<void> Function(DraftFile) remove,
  String what,
) async {
  for (final f in files) {
    try {
      await remove(f);
    } catch (e) {
      logFailure("draft", what, e);
    }
  }
}
