import "l10n/translation.dart";
import "dart:typed_data";

import "package:file/file.dart";

import "file_errors.dart";

/// A file on its way into a workspace from outside Entoli: shared to the app
/// by another one.
///
/// Deliberately not the bytes — a batch waits on screen while a workspace is
/// picked, and holding it as buffers is what a phone gets killed for. Each
/// variant holds whatever its own source already had; [writeTo] is where that
/// becomes a file. See AGENTS.md, "The workspace explorer".
abstract class IncomingFile {
  const IncomingFile(this.path);

  /// Where it lands, relative to the folder it is written into. A folder upload
  /// keeps its shape by naming `notes/today.md` rather than `today.md`, so this
  /// is a path and not a filename — and it comes from outside, so it goes
  /// through `safeRelativePath` before it is joined onto anything.
  final String path;

  /// Put it at [target], which the caller has already made room for, on
  /// whichever filesystem [target] is on.
  ///
  /// Once, and it consumes what it was holding: a staged copy is moved out of
  /// where the platform put it, so a second call has nothing left to write.
  /// Whoever offers a retry has to offer it over files that have not landed
  /// yet, never over the same list again.
  Future<void> writeTo(File target);
}

/// A copy the platform staged on disk before Entoli was told about it —
/// Android's, under the app's cache, because the URI it was shared as is only
/// readable while the task that received it lives. Moved rather than read, and
/// the copy is the fallback for a device where that turns out to cross volumes.
class IncomingStaged extends IncomingFile {
  const IncomingStaged(super.path, this.staged);

  /// Where the platform put it. Consumed by [writeTo], which is also what
  /// stops an abandoned share being left behind twice.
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

/// What a workspace file can do outside Entoli, and what can come back in. Each
/// route is gated the way `Shell.canRunCommands` gates the agent's commands,
/// because the platforms answer differently rather than partially:
///
/// - Desktop opens a file in the viewer it is registered with, and shows a
///   folder in the file manager. It has no share sheet and needs no chooser
///   of its own — the file manager is already pointed at the workspace.
/// - iOS is the same, its file manager being the Files app, which reaches the
///   workspaces through a File Provider.
/// - Android opens a file with an `ACTION_VIEW` intent, sends a selection out
///   through the share sheet, and takes files in the same way: another app
///   shares to Entoli, and [takeShare] is what is waiting when it does.
abstract interface class FileHandoff {
  /// Open [path] in whatever this platform views that kind of file with.
  Future<void> open(String path);

  /// Show [dir] in the platform's file manager, called [fileManager] there;
  /// null is a platform with none to show it in.
  Phrase? get fileManager;
  Future<void> reveal(String dir);

  /// Hand [paths] to the rest of the device through the share sheet. It does
  /// not take a folder, so a selection with one in it goes as a single zip.
  /// False is a platform with no share sheet to hand them to.
  bool get canShare;
  Future<void> export(List<String> paths);

  /// What another app shared to Entoli and nothing has claimed yet. Reading it
  /// empties it, so one share is offered a workspace exactly once.
  Future<List<IncomingFile>> takeShare();

  /// The bytes of a file Entoli was opened with. Where the platform made a
  /// copy only Entoli has — iOS's in the app's Inbox — it goes once read.
  Future<Uint8List> readOpened(OpenedFile file);

  /// A share arrived while the app was already up. The one read at startup
  /// covers the other case, where the share is what launched the app and Dart
  /// was not listening yet.
  Stream<void> get shareArrived;
}

/// A file another app or the file manager opened Entoli with: a path on
/// this machine, or Android's `content://` URI, which only Android reads.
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
