import "l10n/translation.dart";
import "dart:typed_data";

import "package:file/file.dart";

import "file_errors.dart";

/// A file on its way into a workspace from outside Entoli — deliberately not
/// the bytes, which is what a phone gets killed for holding. See AGENTS.md,
/// "The workspace explorer".
abstract class IncomingFile {
  const IncomingFile(this.path);

  /// Where it lands, relative to the folder it is written into — a path, not a
  /// filename, and it comes from outside so `safeRelativePath` before it is
  /// joined onto anything.
  final String path;

  /// Puts it at [target], which the caller has already made room for,
  /// consuming what it held — so a retry goes over the files that have not
  /// landed, never the same list again.
  Future<void> writeTo(File target);
}

/// A copy the platform staged on disk (Android's, under the cache, since the
/// shared URI dies with its receiving task); moved, copying across volumes.
class IncomingStaged extends IncomingFile {
  const IncomingStaged(super.path, this.staged);

  /// Where the platform put it, consumed by [writeTo].
  final String staged;

  @override
  Future<void> writeTo(File target) async {
    final file = target.fileSystem.file(staged);
    try {
      await file.rename(target.path);
    } on FileSystemException catch (e) {
      // Only a rename across volumes is worth a second try. A copy of a file
      // that is not there fails the same way and buries the real cause under
      // its own.
      if (e.isNotFound) rethrow;
      await file.copy(target.path);
      await file.delete();
    }
  }
}

/// What a workspace file can do outside Entoli, and what can come back in; each
/// route is gated the way `Shell.canRunCommands` gates the agent's commands.
abstract interface class FileHandoff {
  Future<void> open(String path);

  Phrase? get fileManager;
  Future<void> reveal(String dir);

  /// Shares [paths]; a selection holding a folder goes as a single zip.
  bool get canShare;
  Future<void> export(List<String> paths);

  /// What another app shared to Entoli, unclaimed; reading it empties it, so
  /// one share is offered a workspace exactly once.
  Future<List<IncomingFile>> takeShare();

  /// The bytes of a file Entoli was opened with; iOS's Inbox copy goes once
  /// read.
  Future<Uint8List> readOpened(OpenedFile file);

  /// A share that arrived while the app was already up; the read at startup
  /// covers a share that launched it.
  Stream<void> get shareArrived;
}

/// A file another app or the file manager opened Entoli with: a path here, or
/// Android's `content://` URI, which only Android reads.
sealed class OpenedFile {
  const OpenedFile();
}

final class OpenedPath extends OpenedFile {
  const OpenedPath(this.path);
  final String path;
}

final class OpenedContent extends OpenedFile {
  const OpenedContent(this.uri);
  final Uri uri;
}
