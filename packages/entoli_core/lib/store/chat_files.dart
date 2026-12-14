import "dart:convert";
import "dart:typed_data";

import "package:crypto/crypto.dart";
import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../model/chat_log.dart";
import "../model/config.dart";
import "../model/documents.dart" show writeThroughRename, writingSuffix;
import "../model/file_errors.dart";
import "../model/log.dart";
import "../model/read_only_dirs.dart";
import "../model/workspace.dart" show confinedPath;

/// The files a chat is made of, as two devices keeping it in step name them:
/// `chat/` for what is beside the conversation and `workspace/` for what its
/// commands made, always with forward slashes.
///
/// Left out are its `state.json` and `meta.json`, which are each device's
/// own; its log, which crosses as records; links; version control's directories, two histories of which cannot
/// be joined file by file; and any file over [maxFileBytes], since one
/// crosses whole.
class ChatFiles {
  ChatFiles(this._config, {ReadOnlyDirs? readOnlyDirs})
    : _readOnly = readOnlyDirs ?? ReadOnlyDirs.none();

  static const maxFileBytes = 256 * 1024 * 1024;

  static const _versionControl = {
    ".svn", "_svn", ".hg", ".bzr", ".jj", ".sl", ".pijul", //
    "_darcs", "cvs", "rcs", "sccs",
  };
  static const _notAsFiles = {
    "chat/state.json",
    "chat/meta.json",
    "chat/conv.jsonl",
    // What this device's agent has not heard: another's would hear it twice.
    "chat/inbox.json",
  };

  /// The hash of a file with nothing in it.
  static final emptyHash = hashOf(const []);

  final AppConfig _config;
  final ReadOnlyDirs _readOnly;

  /// What each file hashed to, and its size and time then.
  final _hashes = <String, (int, DateTime, String)>{};

  ChatFolder of(String chatId, {String? project}) =>
      ChatFolder._(this, chatId, project);

  /// Whether [path] is one a device may name: inside the chat, and not among
  /// what is left out.
  static bool isNameable(String path) {
    final segments = path.split("/");
    return segments.length > 1 &&
        const {"chat", "workspace"}.contains(segments.first) &&
        !path.contains(RegExp(r"[\\:\x00]")) &&
        !segments.any((s) => s.isEmpty || s == "." || s == "..") &&
        // A worktree's, a file that leads to its repository.
        segments.last != ".git" &&
        !segments.take(segments.length - 1).any(_isVersionControl) &&
        !(segments.first == "chat" && path.endsWith(writingSuffix)) &&
        !_notAsFiles.contains(path);
  }

  /// Whether only the chat's own device writes [path]: it has the cards open
  /// in memory.
  static bool isHomeOwned(String path) => path == "chat/sm.json";

  static bool _isVersionControl(String directory) {
    final name = directory.toLowerCase();
    return name.startsWith(".git") || _versionControl.contains(name);
  }

  static String hashOf(List<int> bytes) => sha256.convert(bytes).toString();

  /// What two devices' logs are told to begin alike by.
  static String hashOfLog(Iterable<ChatRecord> records) =>
      hashOf(utf8.encode(encodeLog(records)));

  /// Whether [log] begins with the [lines] whose [hashOfLog] is [hash].
  static bool logBegins(List<ChatRecord> log, int lines, String? hash) =>
      lines == 0 || lines <= log.length && hashOfLog(log.take(lines)) == hash;
}

/// What a file holds, and how large it is in bytes.
typedef ChatFile = ({String hash, int size});

/// One chat's [ChatFiles].
class ChatFolder {
  ChatFolder._(this._files, this.chatId, this.project);

  final ChatFiles _files;
  final String chatId;
  final String? project;

  FileSystem get _fs => _files._config.fs;

  late final _roots = {
    "chat": _files._config.chatDir(chatId, project: project),
    "workspace": _files._config.workspaceDir(chatId, project: project),
  };

  /// Every file by its path, less any that cannot be read.
  Future<Map<String, ChatFile>> files() async => {
    await for (final (path, file) in _walk())
      path: ?await _unlessUnreadable(() => _measure(file)),
  };

  /// [files]' hashes.
  Future<Map<String, String>> index() async =>
      (await files()).map((path, file) => MapEntry(path, file.hash));

  /// Whether anything is at [path], even what [index] leaves out.
  bool holds(String path) {
    final [root, ...rest] = path.split("/");
    final at = p.joinAll([_roots[root]!, ...rest]);
    return _fs.typeSync(at, followLinks: false) !=
        FileSystemEntityType.notFound;
  }

  File get _log => _fs.file(_files._config.convFile(chatId, project: project));

  Future<void> writeLog(Iterable<ChatRecord> records) =>
      writeThroughRename(_fs, _log.path, utf8.encode(encodeLog(records)));

  /// Whether the files and the log come to more than [bytes].
  Future<bool> exceeds(int bytes) async {
    var total = _log.existsSync() ? _log.statSync().size : 0;
    if (total > bytes) return true;
    await for (final (_, file) in _walk()) {
      if ((total += file.statSync().size) > bytes) return true;
    }
    return false;
  }

  Future<Uint8List?> read(String path) async {
    final file = _file(path);
    if (file == null || !file.existsSync()) return null;
    return _unlessUnreadable(file.readAsBytes);
  }

  /// [path]'s hash, or null where there is no such file.
  Future<String?> hash(String path) async {
    final file = _file(path);
    return file != null && file.existsSync()
        ? (await _measure(file)).hash
        : null;
  }

  /// The size in bytes of each of [paths] there is a file at.
  Map<String, int> sizes(Iterable<String> paths) => {
    for (final path in paths)
      if (_file(path)?.statSync() case final stat?
          when stat.type == FileSystemEntityType.file)
        path: stat.size,
  };

  Future<void> write(String path, List<int> bytes) =>
      _change(path, (file) async {
        await file.parent.create(recursive: true);
        // A rename would cost a workspace's script its execute bit.
        await (path.startsWith("chat/")
            ? writeThroughRename(_fs, file.path, bytes)
            : file.writeAsBytes(bytes));
      });

  Future<void> delete(String path) => _change(path, (file) async {
    if (file.existsSync()) await file.delete();
  });

  /// Where the other device's version of [path] goes where both changed it:
  /// named by what it holds, so the same one lands once.
  static String besides(String path, String hash) {
    final extension = p.url.extension(path);
    return "${p.url.withoutExtension(path)} "
        "(conflict ${hash.substring(0, 8)})$extension";
  }

  Future<void> _change(
    String path,
    Future<void> Function(File file) change,
  ) async {
    final file = _file(path);
    if (file == null) {
      throw FileSystemException("not one of a chat's files", path);
    }
    final resources = _files._config.resourcesDir(chatId, project: project);
    if (!p.isWithin(resources, file.path)) return change(file);
    await _files._readOnly.of(resources).write(() => change(file));
  }

  /// The file at [path], or null for one that is not the chat's: one that
  /// leads out of it, through a link on the way included.
  File? _file(String path) {
    if (!ChatFiles.isNameable(path)) return null;
    final [root, ...rest] = path.split("/");
    final at = confinedPath(_fs, _roots[root]!, rest);
    return at == null ? null : _fs.file(at);
  }

  Stream<(String, File)> _walk() async* {
    for (final MapEntry(key: name, value: root) in _roots.entries) {
      yield* _walkIn(_fs.directory(root), name);
    }
  }

  Stream<(String, File)> _walkIn(Directory dir, String at) async* {
    if (!dir.existsSync()) return;
    final entities = dir
        .list(followLinks: false)
        .handleError(_unreadable, test: (e) => e is FileSystemException);
    await for (final entity in entities) {
      final path = "$at/${p.basename(entity.path)}";
      if (entity is Directory) {
        if (!ChatFiles._isVersionControl(p.basename(path))) {
          yield* _walkIn(entity, path);
        }
      } else if (entity is File &&
          ChatFiles.isNameable(path) &&
          entity.statSync().size <= ChatFiles.maxFileBytes) {
        yield (path, entity);
      }
    }
  }

  Future<T?> _unlessUnreadable<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on FileSystemException catch (e) {
      _unreadable(e);
      return null;
    }
  }

  void _unreadable(Object error) {
    // One deleted as it was listed is no failure.
    if (error is FileSystemException && error.isNotFound) return;
    logFailure("sync", "a file of $chatId could not be read", error);
  }

  Future<ChatFile> _measure(File file) async {
    final FileStat(:size, :modified) = file.statSync();
    if (_files._hashes[file.path] case (
      final knownSize,
      final knownModified,
      final hash,
    ) when knownSize == size && knownModified == modified) {
      return (hash: hash, size: size);
    }
    final hash = (await sha256.bind(file.openRead()).first).toString();
    _files._hashes[file.path] = (size, modified, hash);
    return (hash: hash, size: size);
  }
}
