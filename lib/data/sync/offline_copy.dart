import "dart:convert";
import "dart:math";

import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:file/file.dart";
import "package:flutter/foundation.dart" show mapEquals;
import "package:path/path.dart" as p;

/// A paired device's chat kept on this one: what the two last agreed it was,
/// and what has happened to it here since. Its files are an ordinary chat's,
/// in an [OfflineProject].
class OfflineCopy {
  OfflineCopy({
    required this.deviceId,
    required this.state,
    required this.meta,
    Map<String, String>? files,
    Map<String, String>? refused,
    this.lines = 0,
    this.edits = 0,
    this.deleted = false,
  }) : files = files ?? {},
       refused = refused ?? {};

  final String deviceId;

  /// The chat's head and settings as its home device last gave them, the
  /// project included.
  ChatState state;
  ChatMeta meta;

  /// The project it is in here.
  String get project =>
      OfflineProject(deviceId, state.project ?? defaultProjectDir).name;

  /// Each file's hash as this device last took it.
  final Map<String, String> files;

  /// The files its home device could not write, as they were then: this
  /// device's alone until they change.
  final Map<String, String> refused;

  /// How many records its log and its home device's begin alike with.
  int lines;

  /// How many times it was written here since, for its home device to hear,
  /// and for a sync to notice one that came while it was under way.
  int edits;

  bool get changed => edits > 0;

  /// Deleted here, and its home device has not heard.
  bool deleted;

  ChatState? _edited;

  /// The head as it is here, in its home device's project.
  ChatState get head => _edited ?? state;

  void edit(ChatState? to) {
    edits++;
    if (to != null) _edited = to.copyWith(project: state.project);
  }

  void agree(ChatState on, ChatMeta under) {
    state = on;
    meta = under;
    _edited = null;
  }

  /// All that was [sent] is at home, but for what it refused.
  void merged(SentCopy sent) {
    edits = 0;
    agree(head, meta);
    files
      ..clear()
      ..addAll(sent.files)
      ..removeWhere((path, _) => refused.containsKey(path));
  }

  /// What differs of [here], the files as they are now, for its home device
  /// to take.
  List<SyncFileChange> changesTo(Map<String, String> here) => [
    for (final path in {...files.keys, ...here.keys})
      if (files[path] != here[path] &&
          !ChatFiles.isHomeOwned(path) &&
          (here[path] == null || here[path] != refused[path]))
        SyncFileChange(path: path, was: files[path], now: here[path]),
  ];

  /// Whether it is what [answer] says already, having been [sent].
  bool matches(SyncCopyIndex answer, SentCopy sent) =>
      !changed &&
      answer.records.isEmpty &&
      lines == sent.log.length &&
      mapEquals(files, sent.files) &&
      mapEquals(files, answer.files) &&
      state == answer.state &&
      jsonEncode(meta.toJson()) == jsonEncode(answer.meta?.toJson());

  /// Its home device could not write [paths], as it was [sent] them.
  void noteRefused(List<String> paths, SentCopy sent) {
    refused.removeWhere((path, hash) => sent.files[path] != hash);
    for (final path in paths) {
      if (sent.files[path] case final hash?) refused[path] = hash;
    }
  }

  Map<String, Object?> toJson() => {
    "state": state.toJson(),
    "meta": meta.toJson(),
    "files": files,
    "refused": refused,
    "lines": lines,
    "changed": changed,
    "deleted": deleted,
  };

  static OfflineCopy fromJson(String deviceId, Map<String, dynamic> json) =>
      OfflineCopy(
        deviceId: deviceId,
        state: ChatState.fromJson(json["state"] as Map<String, dynamic>),
        meta: ChatMeta.fromJson(json["meta"] as Map<String, dynamic>),
        files: Map<String, String>.from(json["files"] as Map),
        refused: Map<String, String>.from(json["refused"] as Map? ?? {}),
        lines: json["lines"] as int? ?? 0,
        edits: json["changed"] == true ? 1 : 0,
        deleted: json["deleted"] == true,
      );
}

/// What a copy held as it was sent to its home device.
class SentCopy {
  SentCopy(this.files, this.log, int lines) : lines = min(lines, log.length);

  final Map<String, String> files;
  final List<ChatRecord> log;

  /// How much of [log] the home device has already.
  final int lines;

  Iterable<ChatRecord> get shared => log.take(lines);
  Iterable<ChatRecord> get added => log.skip(lines);
}

/// Where the copies are written down: `copies/<chat>.json` in each device's
/// folder of `sync/offline/`, beside the chats themselves.
class OfflineCopyLedger {
  OfflineCopyLedger(this._config) : _write = RenameWriter(_config.fs);

  final AppConfig _config;
  final RenameWriter _write;

  String _dir(String deviceId) =>
      p.join(_config.offlineDeviceDir(deviceId), "copies");

  String _file(OfflineCopy copy) =>
      p.join(_dir(copy.deviceId), "${copy.state.id}.json");

  Future<List<OfflineCopy>> read() async {
    final copies = <OfflineCopy>[];
    final devices = _config.fs.directory(_config.offlineDir);
    if (!devices.existsSync()) return copies;
    await for (final device in devices.list()) {
      final deviceId = p.basename(device.path);
      final dir = _config.fs.directory(_dir(deviceId));
      if (!dir.existsSync()) continue;
      await for (final file in dir.list()) {
        if (file is! File || p.extension(file.path) != ".json") continue;
        try {
          final json = jsonDecode(await file.readAsString());
          copies.add(OfflineCopy.fromJson(deviceId, json));
        } catch (e) {
          logFailure("sync", "a chat kept of $deviceId could not be read", e);
        }
      }
    }
    return copies;
  }

  Future<void> write(OfflineCopy copy) async {
    await _config.fs.directory(_dir(copy.deviceId)).create(recursive: true);
    await _write.write(_file(copy), jsonEncode(copy.toJson()));
  }

  Future<void> remove(OfflineCopy copy) async {
    final file = _config.fs.file(_file(copy));
    if (file.existsSync()) await file.delete();
  }
}
