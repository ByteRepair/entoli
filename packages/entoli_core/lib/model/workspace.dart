import "dart:convert";
import "dart:typed_data";

import "package:file/file.dart";
import "package:freezed_annotation/freezed_annotation.dart";
import "package:path/path.dart" as p;

import "file_handoff.dart";

part "workspace.freezed.dart";
part "workspace.g.dart";

/// One entry of a workspace folder, as the explorer draws it.
@freezed
abstract class WorkspaceEntry with _$WorkspaceEntry {
  /// [size] is in bytes, and zero for a folder — a directory's own size says
  /// nothing about what is in it.
  const factory WorkspaceEntry({
    required String path,
    required String name,
    required bool isDirectory,
    required int size,
  }) = _WorkspaceEntry;

  factory WorkspaceEntry.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceEntryFromJson(json);
}

/// The files of a workspace, for the explorer and its editor, on whichever
/// device they are.
abstract interface class Workspace {
  /// Whether a path in it names a file of this device's, which another app
  /// can be handed.
  bool get isOnDevice;

  /// What is in [dir]: folders first, then files, each by name. A folder that
  /// is not there yet is empty rather than an error — a workspace is created
  /// with the chat and may never be written to.
  Future<List<WorkspaceEntry>> list(String dir);

  /// Read at most [textViewLimit] bytes of [path] as UTF-8, or `null` if what
  /// came back is not text after all — a `.log` the agent wrote as a gzip is a
  /// hand-off rather than a page of mojibake.
  Future<WorkspaceText?> readTextHead(String path);

  /// The whole of [path], for when only its head was read.
  Future<String> readText(String path);

  /// A plain write rather than through a rename: a rename makes a new file,
  /// which drops the mode an agent's script was given.
  Future<void> writeText(String path, String text);

  /// [path] under [name] in the folder it is in, returning where it went. A
  /// name already taken there is refused rather than written over, and so is
  /// one with a separator, which would move it rather than rename it. A
  /// change of case alone is let through: on a disk that ignores case the
  /// new name finds the entry itself.
  Future<String> rename(String path, String name);

  Future<void> createFolder(String dir, String name);

  /// An empty file named [name] in [dir], and its path. Refused where the
  /// name is taken, since creating over a file would leave it looking new.
  Future<String> createFile(String dir, String name);

  /// Remove [paths], each with whatever is under it. One already gone is a
  /// deletion that happened.
  Future<void> deleteEntries(List<String> paths);
}

/// A [Workspace] on this device's disk, which a share drops files into too.
class LocalWorkspace implements Workspace {
  const LocalWorkspace(this.fs);

  final FileSystem fs;

  @override
  bool get isOnDevice => true;

  @override
  Future<List<WorkspaceEntry>> list(String dir) async {
    final directory = fs.directory(dir);
    if (!directory.existsSync()) return const [];
    final entries = [
      for (final entity in await directory.list().toList())
        WorkspaceEntry(
          path: entity.path,
          name: p.basename(entity.path),
          isDirectory: entity is Directory,
          size: entity is Directory ? 0 : entity.statSync().size,
        ),
    ];
    return entries..sort(
      (a, b) => a.isDirectory == b.isDirectory
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : (a.isDirectory ? -1 : 1),
    );
  }

  @override
  Future<WorkspaceText?> readTextHead(String path) async {
    final file = fs.file(path);
    final stat = file.statSync();
    if (stat.type != FileSystemEntityType.file) {
      throw Exception("$path is no longer there");
    }
    final truncated = stat.size > textViewLimit;
    final end = truncated ? textViewLimit : stat.size;
    final read = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, end)) {
      read.add(chunk);
    }
    var bytes = read.takeBytes();
    if (bytes.contains(0)) return null;
    if (truncated) bytes = _withoutCutRune(bytes);
    try {
      return WorkspaceText(utf8.decode(bytes), truncated: truncated);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<String> readText(String path) => fs.file(path).readAsString();

  @override
  Future<void> writeText(String path, String text) =>
      fs.file(path).writeAsString(text);

  /// Write [files] into [dir], creating whatever folders they name. Their paths
  /// were written by another app, so each one is sanitised before it is joined
  /// onto a workspace — see [safeRelativePath].
  ///
  /// One at a time, and each one's bytes are the file's own business: this
  /// makes room and hands over the target, so a staged share is moved and a
  /// restored backup member written. See [IncomingFile].
  ///
  /// Sequential on purpose. Writing them at once would put every file's bytes
  /// in memory together, which is the thing [IncomingFile] exists to avoid, and
  /// buys nothing back — a rename is too cheap to overlap.
  ///
  /// The folders are made first, once each: a restored backup names one
  /// directory hundreds of times, and asking per file is hundreds of redundant
  /// creates in front of the spinner.
  Future<void> writeIncoming(String dir, List<IncomingFile> files) async {
    final targets = [
      for (final file in files) p.join(dir, safeRelativePath(file.path)),
    ];
    for (final folder in {for (final target in targets) p.dirname(target)}) {
      await fs.directory(folder).create(recursive: true);
    }
    for (var i = 0; i < files.length; i++) {
      await files[i].writeTo(fs.file(targets[i]));
    }
  }

  @override
  Future<String> rename(String path, String name) async {
    if (name.contains("/") || name.contains(r"\")) {
      throw FileSystemException("A name cannot hold a slash", name);
    }
    final to = p.join(p.dirname(path), safeRelativePath(name));
    if (to == path) return path;
    if (to.toLowerCase() != path.toLowerCase() &&
        await fs.type(to) != FileSystemEntityType.notFound) {
      throw FileSystemException("\"$name\" is already there", to);
    }
    if (await fs.type(path) == FileSystemEntityType.directory) {
      await fs.directory(path).rename(to);
    } else {
      await fs.file(path).rename(to);
    }
    return to;
  }

  @override
  Future<void> createFolder(String dir, String name) =>
      fs.directory(p.join(dir, safeRelativePath(name))).create(recursive: true);

  @override
  Future<String> createFile(String dir, String name) async {
    final path = p.join(dir, safeRelativePath(name));
    if (await fs.type(path) != FileSystemEntityType.notFound) {
      throw FileSystemException("\"$name\" is already there", path);
    }
    await fs.file(path).create(recursive: true, exclusive: true);
    return path;
  }

  /// The lookups go out in one wave and the deletions in another, for the
  /// reason [list] stats in one: a selection never holds a path inside another
  /// it holds, so nothing here is ordered, and awaiting per path is one lookup
  /// at a time in front of the busy bar.
  @override
  Future<void> deleteEntries(List<String> paths) async {
    final types = await Future.wait(paths.map(fs.type));
    await Future.wait([
      for (final (index, path) in paths.indexed)
        if (types[index] == FileSystemEntityType.directory)
          fs.directory(path).delete(recursive: true)
        else if (types[index] != FileSystemEntityType.notFound)
          fs.file(path).delete(),
    ]);
  }
}

/// What each change to a [GuardedWorkspace] runs inside.
typedef WriteGuard = Future<T> Function<T>(Future<T> Function() write);

/// A workspace kept read-only between the app's writes, unlocked by a
/// [WriteGuard] for each one alone: a skill's folder.
class GuardedWorkspace implements Workspace {
  const GuardedWorkspace(this._workspace, this._guard);

  final Workspace _workspace;
  final WriteGuard _guard;

  @override
  bool get isOnDevice => _workspace.isOnDevice;

  @override
  Future<List<WorkspaceEntry>> list(String dir) => _workspace.list(dir);

  @override
  Future<WorkspaceText?> readTextHead(String path) =>
      _workspace.readTextHead(path);

  @override
  Future<String> readText(String path) => _workspace.readText(path);

  @override
  Future<void> writeText(String path, String text) =>
      _guard(() => _workspace.writeText(path, text));

  @override
  Future<String> rename(String path, String name) =>
      _guard(() => _workspace.rename(path, name));

  @override
  Future<void> createFolder(String dir, String name) =>
      _guard(() => _workspace.createFolder(dir, name));

  @override
  Future<String> createFile(String dir, String name) =>
      _guard(() => _workspace.createFile(dir, name));

  @override
  Future<void> deleteEntries(List<String> paths) =>
      _guard(() => _workspace.deleteEntries(paths));
}

/// The most of a file the viewer reads. A workspace holds the agent's logs, so
/// there is no upper bound on what a tap can land on; what drawing that much
/// costs is in `packages/entoli_core/lib/view/workspace/AGENTS.md`.
const textViewLimit = 256 * 1024;

@freezed
abstract class WorkspaceText with _$WorkspaceText {
  const factory WorkspaceText(String text, {required bool truncated}) =
      _WorkspaceText;

  factory WorkspaceText.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceTextFromJson(json);
}

/// Whether the viewer should try [name] at all — the half of the rule that
/// decides without a read, [readTextHead] being the other.
///
/// No extension counts, since `README` and `Makefile` have none; a dotfile
/// reaches that same branch because `package:path` reads a leading dot as a
/// name rather than as an extension.
bool looksTextual(String name) {
  final extension = p.extension(name).toLowerCase();
  return extension.isEmpty || _textExtensions.contains(extension.substring(1));
}

const _textExtensions = {
  "txt",
  "md",
  "markdown",
  "rst",
  "log",
  "csv",
  "tsv",
  "json",
  "jsonl",
  "yaml",
  "yml",
  "toml",
  "ini",
  "cfg",
  "conf",
  "env",
  "lock",
  "xml",
  "html",
  "htm",
  "css",
  "scss",
  "svg",
  "diff",
  "patch",
  "properties",
  "dart",
  "py",
  "js",
  "mjs",
  "cjs",
  "ts",
  "tsx",
  "jsx",
  "sh",
  "bash",
  "zsh",
  "fish",
  "c",
  "h",
  "cc",
  "cpp",
  "hpp",
  "rs",
  "go",
  "java",
  "kt",
  "kts",
  "swift",
  "rb",
  "php",
  "lua",
  "sql",
  "r",
  "m",
  "pl",
  "vim",
  "gradle",
};

/// The cap falls on a byte, so the last character can be half of one. Dropping
/// it is the difference between a truncated file and one that reads as binary.
///
/// The walk back stops at four, since no UTF-8 rune is longer than that.
Uint8List _withoutCutRune(Uint8List bytes) {
  var start = bytes.length - 1;
  while (start >= 0 &&
      bytes.length - start < 4 &&
      bytes[start] & 0xc0 == 0x80) {
    start--;
  }
  if (start < 0 || bytes[start] < 0xc0) return bytes;
  final needed = bytes[start] >= 0xf0 ? 4 : (bytes[start] >= 0xe0 ? 3 : 2);
  return bytes.length - start >= needed
      ? bytes
      : Uint8List.sublistView(bytes, 0, start);
}

/// Whether [path] is [root] itself or under it, for two resolved paths. The
/// check is an exact prefix plus a separator, so a sibling that only shares
/// the root's spelling — `/workspace` and `/workspace-two` — is not under it.
bool isUnder(String path, String root) =>
    path == root || path.startsWith("$root${p.separator}");

/// The path [segments] name under [root], or null where they lead out of it,
/// through a link on the way included.
String? confinedPath(FileSystem fs, String root, Iterable<String> segments) {
  var at = root;
  for (final segment in segments) {
    at = p.join(at, segment);
    if (!p.isWithin(root, at) || fs.isLinkSync(at)) return null;
  }
  return at;
}

/// A path from outside, made safe to join onto a workspace. `..` and a leading
/// separator are what this exists for: a shared file names itself, and one
/// naming `../../settings.json` would otherwise be written there. Everything
/// left is kept, so a shared folder keeps its shape.
String safeRelativePath(String path) {
  final segments = path
      .split(_separator)
      .where((s) => s.isNotEmpty && s != "." && s != "..")
      .map(_safeSegment)
      .toList();
  return segments.isEmpty ? "file" : segments.join(p.separator);
}

/// [title], prose, as one file name: a slash in it is not a folder, it is
/// cut at 80 characters, and a name Windows keeps for a device is not one.
/// [empty] where nothing of it is left.
String safeFileName(String title, {String empty = "file"}) {
  final safe = title.replaceAll(_separator, "-").replaceAll(_unsafe, "_");
  var name = String.fromCharCodes(safe.trim().runes.take(80)).trim();
  if (_deviceName.hasMatch(name)) name = "${name}_";
  return name.isEmpty ? empty : name;
}

final _deviceName = RegExp(
  r"^(con|prn|aux|nul|com\d|lpt\d)$",
  caseSensitive: false,
);

/// A drive letter or a colon is a path on Windows and a filename everywhere
/// else, so it goes with the rest of what a filesystem will not take.
String _safeSegment(String segment) {
  final safe = segment.replaceAll(_unsafe, "_").trim();
  return safe.isEmpty ? "file" : safe;
}

/// Both compiled once. A restore runs this per archive entry and per segment of
/// each, where a pattern built per call is a compile per segment.
final _separator = RegExp(r"[/\\]");
final _unsafe = RegExp(r'[\x00-\x1f<>:"|?*]');
