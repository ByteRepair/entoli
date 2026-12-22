import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:isolate";

import "package:file/local.dart";
import "package:archive/archive_io.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/migrations.dart";
import "package:entoli_core/store/zip.dart" show linkTargetOf;
import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/workspace.dart";
import "package:entoli_files/entoli_files.dart" show zipTo;

/// The whole data directory as a zip, and back again. See AGENTS.md,
/// "Backing it all up".

/// What the manifest says this is; a zip without one is refused before anything
/// is deleted.
const backupFormat = "entoli-backup";

/// Bumped when a reader would have to be told something new. A manifest
/// claiming a higher one is refused rather than half-restored.
const backupVersion = 1;

/// The manifest's name in the archive — meta about the backup rather than a
/// file of the data directory. One at this path would be shadowed by it.
const manifestName = "backup-meta.json";

/// The provider keys, where the export was asked to carry them: meta beside
/// the manifest, since they are the secret store's and not a file of the
/// data directory.
const keysName = "backup-keys.json";

/// The MCP servers' headers, variables and client secrets, by their keys in
/// the secret store, where the user asked for them.
const mcpSecretsName = "backup-mcp-secrets.json";

/// A backup that cannot be read. The message is shown to the user, so it says
/// what is wrong with the file rather than where the read gave up.
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A backup that has been opened and agreed with: what the confirm says about
/// it, read from the archive's directory so a size or a count reads no member.
/// The file is closed by the time this exists; the restore opens it by [path].
class Backup {
  const Backup._(
    this.path,
    this.members,
    this.chats,
    this.size, {
    this.createdAt,
    this.providerKeys = const {},
    this.mcpSecrets = const {},
  });

  final String path;

  /// Every member's name but the manifest's, which describes the backup
  /// rather than belonging to the data directory.
  final List<String> members;

  /// How many chats it holds, counted from the `state.json` each one has rather
  /// than stored in the manifest, and matched against the layout since the agent
  /// can write a `state.json` of its own into a workspace.
  final int chats;

  /// What it comes to unpacked, the number worth saying rather than the file on
  /// disk.
  final int size;

  /// Null where the manifest did not say, which a hand-made one may not.
  final DateTime? createdAt;

  final Map<String, String> providerKeys;

  final Map<String, String> mcpSecrets;
}

const _disk = LocalFileSystem();
const _workspace = LocalWorkspace(_disk);

/// `projects/<name>/chats/<id>/state.json`, which is where `AppConfig` puts one
/// and nowhere else.
final _chatState = RegExp(r"^projects/[^/]+/chats/[^/]+/state\.json$");

/// Every file under the data directory, as the zip a backup is, written to
/// [to] a member at a time on an isolate of its own, so a large file does not
/// hold up a frame. [log] hears each top-level folder, and each one under it.
/// [providerKeys] and [mcpSecrets] go in beside the files where given.
Future<void> writeBackup(
  AppConfig config,
  String to, {
  StringSink? log,
  Map<String, String> providerKeys = const {},
  Map<String, String> mcpSecrets = const {},
}) async {
  final dataDir = config.dataDir;
  final machineLocal = config.machineLocalFiles;
  // The lines arrive on a port of their own, so they may trail the result:
  // the isolate's null is the last of them. The isolate's closure must
  // capture only what it names: a completer or the log would not cross.
  final progress = ReceivePort();
  final send = progress.sendPort;
  final zipped = Isolate.run(
    () => _zipData(dataDir, machineLocal, to, send, providerKeys, mcpSecrets),
  );
  await for (final line in progress) {
    if (line == null) break;
    log?.writeln(line);
  }
  await zipped;
}

/// The zip itself, on the isolate, ending its [progress] with a null.
Future<void> _zipData(
  String dataDir,
  List<String> machineLocal,
  String to,
  SendPort progress,
  Map<String, String> providerKeys,
  Map<String, String> mcpSecrets,
) async {
  // A walk visits a folder's members together, so each is said once.
  String? last;
  try {
    final realDataDir = Directory(dataDir).resolveSymbolicLinksSync();
    await zipTo(
      to,
      [dataDir],
      base: dataDir,
      // The half of a rename that a kill landed in. Nothing reads one, and a
      // restore that put it back would put back a torn write.
      skip: (path) =>
          path.endsWith(writingSuffix) ||
          machineLocal.any((f) => p.equals(path, f)),
      // The top-level `sync/` holds private keys, and restoring it would
      // unpair this device. A project's `rootfs/` is re-fetchable and holds
      // proot's mode-0000 stubs the walker cannot list (see `tree_ops.dart`).
      // Matched by position: a workspace folder with either name is the
      // user's data.
      skipDir: (path) {
        final parts = p.split(p.relative(path, from: dataDir));
        return (parts.length == 1 && parts[0] == "sync") ||
            (parts.length == 3 &&
                parts[0] == "projects" &&
                parts[2] == "rootfs");
      },
      // What a backup holds is the data directory's: a link that leads out of
      // every project's workspace goes in as the link, not what it reaches.
      // Against the real path, since the data directory may sit under a link.
      followInto: (real) {
        final parts = p.split(p.relative(real, from: realDataDir));
        return parts.length >= 3 &&
            parts[0] == "projects" &&
            parts[2] == "workspace";
      },
      extra: [
        ArchiveFile.string(
          manifestName,
          jsonEncode({
            "format": backupFormat,
            "version": backupVersion,
            "createdAt": DateTime.now().toUtc().toIso8601String(),
          }),
        ),
        if (providerKeys.isNotEmpty)
          ArchiveFile.string(keysName, jsonEncode(providerKeys)),
        if (mcpSecrets.isNotEmpty)
          ArchiveFile.string(mcpSecretsName, jsonEncode(mcpSecrets)),
      ],
      onMember: (name) {
        final parts = p.split(name);
        final folder = p.joinAll(parts.take(parts.length > 2 ? 2 : 1));
        if (folder != last) progress.send("Adding ${last = folder}");
      },
    );
  } finally {
    progress.send(null);
  }
}

/// Open the backup at [path] and check the manifest, on an isolate of its own:
/// the directory of a large zip is a read per member. Everything that can be
/// refused is refused here, before the user is asked, so the confirm is only
/// ever shown for a file that will restore.
Future<Backup> openBackup(String path) => Isolate.run(() async {
  final input = InputFileStream(path);
  try {
    final archive = _decoded(input);
    final members = [
      for (final file in archive.files)
        if (!_meta.contains(file.name)) file,
    ];
    return Backup._(
      path,
      [for (final file in members) file.name],
      members.where((file) => _chatState.hasMatch(file.name)).length,
      members.fold(0, (total, file) => total + file.size),
      createdAt: _createdAt(archive),
      providerKeys: _keysOf(archive, keysName, "its provider keys"),
      mcpSecrets: _keysOf(archive, mcpSecretsName, "its MCP secrets"),
    );
  } finally {
    await input.close();
  }
});

/// [input] as a backup's archive, refused where it is not one.
Archive _decoded(InputFileStream input) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeStream(input);
  } catch (_) {
    throw const BackupFormatException("it is not a zip file");
  }
  final manifest = archive.findFile(manifestName);
  if (manifest == null) {
    throw const BackupFormatException("it is not an Entoli backup");
  }
  final Object? document;
  try {
    document = jsonDecode(utf8.decode(manifest.readBytes() ?? const []));
  } catch (_) {
    throw const BackupFormatException("its manifest cannot be read");
  }
  if (document is! Map || document["format"] != backupFormat) {
    throw const BackupFormatException("it is not an Entoli backup");
  }
  final version = document["version"];
  if (version is! int || version > backupVersion) {
    throw const BackupFormatException(
      "it was made by a newer version of Entoli",
    );
  }
  return archive;
}

/// The members about the backup rather than of the data directory.
const _meta = {manifestName, keysName, mcpSecretsName};

/// The secrets in [name], said as [what] where they cannot be read.
Map<String, String> _keysOf(Archive archive, String name, String what) {
  final file = archive.findFile(name);
  if (file == null) return const {};
  try {
    final keys = jsonDecode(utf8.decode(file.readBytes() ?? const []));
    return {
      if (keys is Map)
        for (final MapEntry(:key, :value) in keys.entries)
          if (value is String && value.isNotEmpty) "$key": value,
    };
  } on FormatException {
    throw BackupFormatException("$what cannot be read");
  }
}

DateTime? _createdAt(Archive archive) {
  final manifest = archive.findFile(manifestName)!.readBytes() ?? <int>[];
  final document = jsonDecode(utf8.decode(manifest)) as Map;
  return DateTime.tryParse(document["createdAt"] as String? ?? "");
}

/// Put a backup back, replacing what is in the data directory rather than
/// merging. Unpacked beside it and swapped in by two renames so a failed
/// restore leaves it as it was; the [AppConfig.machineLocalFiles] come across,
/// and the replaced directory is left for [recoverRestore]. Nothing of the app
/// may be running over these files, which is `AppRestart`'s to arrange;
/// [deleteTree] clears what an earlier restore left, past proot's mode-0000
/// stubs under `projects/<project>/rootfs/` and the read-only skill
/// directories.
Future<void> restoreBackup(
  AppConfig config,
  Backup backup, {
  required Future<void> Function(String path) deleteTree,
}) {
  final dataDir = config.dataDir;
  final machineLocal = config.machineLocalFiles;
  final from = backup.path;
  return Isolate.run(() => _restore(from, dataDir, machineLocal, deleteTree));
}

Future<void> _restore(
  String from,
  String dataDir,
  List<String> machineLocal,
  Future<void> Function(String path) deleteTree,
) async {
  final staged = restoringDirOf(dataDir);
  final replaced = replacedDirOf(dataDir);
  await _clear(staged, deleteTree);
  await _clear(replaced, deleteTree);

  try {
    await Directory(staged).create(recursive: true);
    final input = InputFileStream(from);
    try {
      final members = [
        for (final file in _decoded(input).files)
          if (!_meta.contains(file.name)) file,
      ];
      // A member's name was written by whoever made the zip, and
      // `writeIncoming` is where a path from outside is made safe to join
      // onto a directory.
      await _workspace.writeIncoming(staged, [
        for (final member in members)
          if (!member.isDirectory && linkTargetOf(member) == null)
            _RestoredFile(member),
      ]);
      for (final member in members) {
        if (linkTargetOf(member) case final target?) {
          await _restoreLink(staged, member.name, target);
        }
      }
      for (final member in members) {
        if (member.isDirectory) {
          await _workspace.createFolder(staged, member.name);
        }
      }
    } finally {
      await input.close();
    }
    for (final file in machineLocal) {
      if (File(file).existsSync()) {
        await File(file).copy(p.join(staged, p.relative(file, from: dataDir)));
      }
    }
    // A backup holding none of them is still a working app afterwards, and
    // one made by an older build unpacks that build's layout.
    await runMigrations(
      _disk,
      staged,
      fresh: await AppConfig.forDirectory(_disk, staged).ensureDirs(),
      deleteTree: deleteTree,
    );
  } catch (_) {
    await _clear(staged, deleteTree);
    rethrow;
  }

  await Directory(dataDir).rename(replaced);
  try {
    await Directory(staged).rename(dataDir);
  } catch (_) {
    await _putBack(dataDir);
    rethrow;
  }
}

/// A link the backup kept as one, put back at [name] under [staged]. Windows
/// makes one only with a privilege a user often lacks: a line, and the rest
/// of the restore goes on.
Future<void> _restoreLink(String staged, String name, String target) async {
  final at = p.join(staged, safeRelativePath(name));
  try {
    await Directory(p.dirname(at)).create(recursive: true);
    await Link(at).create(target);
  } on FileSystemException catch (e) {
    logFailure("backup", "a link could not be restored", e.osError);
  }
}

/// What a restore leaves to the next launch, called before the data directory
/// is read: a missing data directory beside a replaced one — a kill between
/// its two renames — is put back, and the replaced directory of a finished
/// restore is deleted unawaited.
Future<void> recoverRestore(
  String dataDir, {
  required Future<void> Function(String path) deleteTree,
}) async {
  if (!Directory(dataDir).existsSync()) {
    await _putBack(dataDir);
    return;
  }
  unawaited(
    _clear(replacedDirOf(dataDir), deleteTree).catchError(
      (Object e) => logFailure("backup", "replaced data not deleted: $e"),
    ),
  );
}

Future<void> _putBack(String dataDir) async {
  final replaced = Directory(replacedDirOf(dataDir));
  if (replaced.existsSync()) await replaced.rename(dataDir);
}

/// Deletes [path] where it is there. A delete that raced another to the same
/// tree — the launch's sweep and a restore started straight after — is done
/// when the tree is gone, whichever of them finished it.
Future<void> _clear(
  String path,
  Future<void> Function(String path) deleteTree,
) async {
  if (!Directory(path).existsSync()) return;
  try {
    await deleteTree(path);
  } catch (_) {
    if (Directory(path).existsSync()) rethrow;
  }
}

/// Where a restore unpacks a backup before swapping it in, beside [dataDir] so
/// the swap is a rename on one filesystem.
String restoringDirOf(String dataDir) => "$dataDir.restoring";

String replacedDirOf(String dataDir) => "$dataDir.replaced";

/// A member on its way out of the archive, which is what `IncomingFile` already
/// describes: bytes that have not been read yet, read once, as they are
/// written. Being able to add a variant from outside `file_handoff.dart` is why
/// that class is abstract rather than sealed.
class _RestoredFile extends IncomingFile {
  _RestoredFile(this.member) : super(member.name);

  final ArchiveFile member;

  @override
  Future<void> writeTo(File target) async {
    // Decompressed straight into the file, so the largest member costs a
    // buffer rather than its whole size. The restore is on the disk, which
    // is the only filesystem `OutputFileStream` writes.
    final output = OutputFileStream(target.path);
    try {
      member.writeContent(output);
    } finally {
      await output.close();
    }
  }
}

/// What the export writes the file as; the time is in it because the Android
/// share sheet has no dialog to rename a second backup in.
String backupFilename(DateTime now) {
  String two(int value) => value.toString().padLeft(2, "0");
  return "entoli-backup-${now.year}-${two(now.month)}-${two(now.day)}"
      "-${two(now.hour)}${two(now.minute)}.zip";
}
