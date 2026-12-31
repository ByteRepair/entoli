import "dart:convert";

import "package:collection/collection.dart";
import "package:file/file.dart";
import "package:path/path.dart" as p;

import "log.dart";

/// Downloaded models, each in a directory of its own: its files, a record of
/// what they are (`model.json`), and a marker written last. **The record is
/// what lists a model**: a catalog is only where some were fetched from, so
/// one it drops stays listed, and runs, until it is deleted.
///
/// The list is cached, since pickers read it synchronously and often; only
/// [recordInstalled], [forget] and [rescan] change it.
mixin ModelRecords<M> {
  FileSystem get fileSystem;

  /// The directories holding one directory per model, named by its id.
  Iterable<String> get recordRoots;

  /// The `[tag]` a record that will not read is logged under.
  String get logTag;

  String idOf(M model);
  Map<String, Object?> encode(M model);

  /// Null where [json] does not say enough; [directory] is for what a record
  /// leaves to the files.
  M? decode(Object? json, String directory);

  /// A whole directory with no record, as a build before records left it.
  /// Throws or answers null where it cannot be described.
  M? describeUnrecorded(String id, String directory);

  /// Whether [directory] still holds what [model] needs; a record can predate
  /// a file its engine now wants.
  bool holdsAll(M model, String directory) => true;

  /// Written last, and the whole of what "installed" means: a directory
  /// without it is a download killed halfway through.
  static const marker = ".complete";
  static const record = "model.json";

  List<M>? _downloaded;

  List<M> downloadedSync() => _downloaded ??= _scan();

  M? downloadedOfSync(String id) =>
      downloadedSync().firstWhereOrNull((m) => idOf(m) == id);

  /// The ids on disk, read again.
  Set<String> rescan() {
    _downloaded = null;
    return {for (final model in downloadedSync()) idOf(model)};
  }

  /// [model] recorded into [directory], its files already there; the marker
  /// goes last.
  Future<void> recordInstalled(M model, String directory) async {
    await _file(directory, record).writeAsString(jsonEncode(encode(model)));
    await _file(directory, marker).writeAsString("");
    _downloaded = [..._without(idOf(model)), model];
  }

  /// [id] off the list, once its directory is gone; a list not yet read has
  /// nothing to forget.
  void forget(String id) {
    if (_downloaded != null) _downloaded = _without(id);
  }

  List<M> _without(String id) =>
      downloadedSync().where((m) => idOf(m) != id).toList();

  File _file(String directory, String name) =>
      fileSystem.file(p.join(directory, name));

  List<M> _scan() => [
    for (final root in recordRoots)
      if (fileSystem.directory(root) case final dir when dir.existsSync())
        for (final entry
            in dir.listSync()..sort((a, b) => a.path.compareTo(b.path)))
          if (entry is Directory && _file(entry.path, marker).existsSync())
            ?_read(entry.path),
  ];

  M? _read(String directory) {
    final id = p.basename(directory);
    final file = _file(directory, record);
    try {
      final M? model;
      if (file.existsSync()) {
        model = decode(jsonDecode(file.readAsStringSync()), directory);
      } else {
        model = describeUnrecorded(id, directory);
        if (model != null) file.writeAsStringSync(jsonEncode(encode(model)));
      }
      if (model == null) {
        logFailure(logTag, "nothing says what the downloaded model $id is");
        return null;
      }
      return holdsAll(model, directory) ? model : null;
    } catch (e) {
      logFailure(logTag, "could not read the downloaded model $id", e);
      return null;
    }
  }
}
