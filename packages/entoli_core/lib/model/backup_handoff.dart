import "file_picker.dart" show FileTypes;

/// The backup on its way out of the app and back in; `FileHandoff` is the same
/// job for a workspace file and this is not one — see AGENTS.md, "Backing it
/// all up". Ungated, unlike that port, since every platform has somewhere to
/// put a file. Files rather than bytes both ways, so a backup need not fit in
/// memory.
abstract interface class BackupHandoff {
  /// Hand the user a file called [name], which [write] makes at the path it is
  /// given, where the user chose. False is a cancel.
  Future<bool> save(
    String name,
    Future<void> Function(String path) write, {
    required FileTypes types,
  });

  Future<String?> pick();
}

const backupFileTypes = FileTypes(
  label: "Entoli backup",
  extensions: ["zip"],
  mimeTypes: ["application/zip"],
  uniformTypeIdentifiers: ["public.zip-archive"],
);
