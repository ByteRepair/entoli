import "package:file/file.dart";
import "package:path/path.dart" as p;

import "l10n/translation.dart";
import "shell.dart" show isTildePath, pathInside, pathsOverlap;

/// Why a folder cannot be granted for writing outside the workspaces — as a
/// project's work folder up front, or by an `add_directory` banner. One list
/// for both doors, since what either opens is the same sandbox grant.
enum FolderRefusal {
  missing,

  notADirectory,

  /// The filesystem's root, which holds everything.
  root,

  /// The machine user's home, or a folder holding it.
  home,

  /// The app's own data tree, anything under it, or anything holding it.
  appData,

  /// A folder holding the workspaces.
  workspaces;

  Phrase get message => switch (this) {
    missing || notADirectory => Phrase((tr) => tr.model.thatIsNotAFolder),
    root => Phrase((tr) => tr.model.theWholeDiskCannotBe),
    home => Phrase((tr) => tr.model.yourHomeFolderOrOne),
    appData => Phrase((tr) => tr.model.thatFolderHoldsTheApps),
    workspaces => Phrase((tr) => tr.model.thatFolderHoldsTheProjects),
  };

  Phrase get row => switch (this) {
    missing || notADirectory => Phrase((tr) => tr.model.missingOnThisDevice),
    root => Phrase((tr) => tr.model.theWholeDiskSoIt),
    home => Phrase((tr) => tr.model.yourHomeFolderOrAbove),
    appData => Phrase((tr) => tr.model.holdsTheAppsOwnData),
    workspaces => Phrase((tr) => tr.model.holdsTheProjectsWorkspaceSo),
  };
}

/// Why [dir] cannot be granted, or null where it can. [home] is the machine
/// user's, [dataDir] the app's (null in a test that does not reach it), and
/// [workspaces] the chat's and the project's.
FolderRefusal? refuseFolder(
  FileSystem fs,
  String dir, {
  required String? dataDir,
  required String? home,
  List<String> workspaces = const [],
}) {
  final type = fs.typeSync(dir);
  if (type == FileSystemEntityType.notFound) return FolderRefusal.missing;
  if (type != FileSystemEntityType.directory) {
    return FolderRefusal.notADirectory;
  }
  if (p.dirname(p.normalize(dir)) == p.normalize(dir)) {
    return FolderRefusal.root;
  }
  if (home != null && pathInside(home, dir)) return FolderRefusal.home;
  if (dataDir != null && pathsOverlap(fs, dir, dataDir)) {
    return FolderRefusal.appData;
  }
  if (workspaces.any((w) => pathInside(w, dir))) {
    return FolderRefusal.workspaces;
  }
  return null;
}

/// Whether [path], a writable directory a tier persisted, grants anything to
/// the turn reading it: one [refuseFolder] refuses now — moved, deleted, or
/// over the app's data — grants nothing, so a command cannot make it again
/// under the grant. A `~` path stands: the gate resolves it first.
bool grantsNow(
  FileSystem fs,
  String path, {
  required String? dataDir,
  required String? home,
  List<String> workspaces = const [],
}) =>
    isTildePath(path) ||
    refuseFolder(
          fs,
          path,
          dataDir: dataDir,
          home: home,
          workspaces: workspaces,
        ) ==
        null;
