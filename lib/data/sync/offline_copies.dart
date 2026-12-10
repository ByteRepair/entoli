import "dart:async";
import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project.dart"
    show ProjectRef, defaultProjectDir, isProjectDirName;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:file/file.dart";
import "package:flutter/foundation.dart" show mapEquals;
import "package:path/path.dart" as p;

import "offline_link.dart";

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
  bool _is(SyncCopyIndex answer, _Sent sent) =>
      !changed &&
      answer.records.isEmpty &&
      lines == sent.log.length &&
      mapEquals(files, sent.files) &&
      mapEquals(files, answer.files) &&
      state == answer.state &&
      jsonEncode(meta.toJson()) == jsonEncode(answer.meta?.toJson());

  /// Its home device could not write [paths], as it was [sent] them.
  void _keepTo(List<String> paths, _Sent sent) {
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
class _Sent {
  _Sent(this.files, this.log, int lines) : lines = min(lines, log.length);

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

/// The paired devices' chats this device keeps, so that they can be read and
/// carried on while their own device is away.
///
/// Online, a chat is its mirror and the copy only follows it. Away, the copy
/// is the chat. Back, what was done here goes to the chat's device, which
/// merges it, and the copy stays in use until it has.
class OfflineCopies {
  OfflineCopies(
    this._repo,
    this._files,
    this._ledger,
    this._link, {
    required this.byDefault,
  });

  final ChatRepository _repo;
  final ChatFiles _files;
  final OfflineCopyLedger _ledger;
  final OfflineLink _link;

  /// Whether this device keeps a chat that does not say.
  final bool Function() byDefault;

  final _copies = <String, OfflineCopy>{};

  /// The chats being deleted here alone, which is no deletion to pass on.
  final _dropping = <String>{};

  /// Per peer, the chats to bring up to date, where any are.
  final _waiting = <String, Set<String>>{};

  /// What is being written now.
  final _writing = <Future<void>>{};

  Future<void> _start(Future<void> work) {
    _writing.add(work);
    return work.whenComplete(() => _writing.remove(work));
  }

  /// Every peer is gone: once nothing of theirs is still being written.
  Future<void> settled() async {
    while (_writing.isNotEmpty) {
      await Future.wait([..._writing]);
    }
  }

  Future<void> load() async {
    for (final copy in await _ledger.read()) {
      if (await _repo.isOwn(copy.state.id)) {
        await _ledger.remove(copy);
      } else {
        _copies[copy.state.id] = copy;
      }
    }
    _link.copiesChanged();
  }

  /// The copy kept of [chatId].
  OfflineCopy? operator [](String chatId) =>
      _copies[chatId]?.deleted ?? true ? null : _copies[chatId];

  Iterable<OfflineCopy> get kept => _copies.values.where((c) => !c.deleted);

  /// Deleted here, and waiting to be where it lives.
  bool isDeleted(String chatId) => _copies[chatId]?.deleted ?? false;

  /// Whether the copy is the chat, rather than its mirror.
  bool inUse(String chatId) => switch (this[chatId]) {
    final copy? => copy.changed || !_link.online.contains(copy.deviceId),
    null => false,
  };

  /// [peerId] is up, and these are its chats.
  void greet(String peerId, Iterable<String> chatIds) {
    final listed = chatIds.toSet();
    for (final copy in [..._copies.values]) {
      if (copy.deviceId != peerId) continue;
      // It may have been a full disk: tried again once a connection.
      copy.refused.clear();
      if (!copy.deleted) continue;
      if (listed.contains(copy.state.id)) {
        _tellDeleted(copy);
      } else {
        unawaited(dropped(copy.state.id));
      }
    }
    // Those kept already first, which may have something to give. Any other
    // told to be kept, its device says.
    for (final chatId in {
      ..._copies.keys.where(listed.contains),
      if (byDefault()) ...listed,
    }) {
      refresh(peerId, chatId);
    }
  }

  /// Bring the copy of [chatId] up to date, or make or drop it.
  void refresh(String peerId, String chatId) {
    // It names a folder.
    if (!isProjectDirName(chatId) || isDeleted(chatId)) return;
    if (_waiting[peerId] case final waiting?) {
      waiting.add(chatId);
    } else {
      _waiting[peerId] = {chatId};
      _start(_drain(peerId));
    }
  }

  Future<void> _drain(String peerId) async {
    final waiting = _waiting[peerId]!;
    while (waiting.isNotEmpty && _link.online.contains(peerId)) {
      final chatId = waiting.first;
      waiting.remove(chatId);
      try {
        await _sync(peerId, chatId);
      } catch (e) {
        logFailure("sync", "keeping $chatId offline failed", e);
      }
    }
    _waiting.remove(peerId);
  }

  /// The chat is gone from its device, or is not to be kept: so is the copy.
  Future<void> dropped(String chatId) async {
    final copy = _copies.remove(chatId);
    if (copy != null) await _start(_remove(copy));
  }

  /// [peerId] is unpaired, and everything kept of it goes.
  Future<void> forget(String peerId) async {
    for (final copy in [..._copies.values]) {
      if (copy.deviceId == peerId) await dropped(copy.state.id);
    }
    await _repo.deleteCopies(peerId);
  }

  Future<void> _remove(OfflineCopy copy) async {
    final chatId = copy.state.id;
    _dropping.add(chatId);
    try {
      await _ledger.remove(copy);
      await _repo.deleteHere(chatId);
    } catch (e) {
      logFailure("sync", "the copy of $chatId could not be deleted", e);
    } finally {
      _dropping.remove(chatId);
    }
    _link.copiesChanged();
  }

  /// Whether [event] is about a copy, rather than a chat of this device's.
  bool heard(RepoEvent event) {
    if (event case ProjectSettingsChanged(:final project)) {
      final copy = kept.where((c) => c.project == project).firstOrNull;
      if (copy != null && _link.online.contains(copy.deviceId)) {
        refresh(copy.deviceId, copy.state.id);
      }
      return OfflineProject.parse(project) != null;
    }
    final chatId = switch (event) {
      Appended(:final chatId) ||
      MetaChanged(:final chatId) ||
      CardStatesChanged(:final chatId) ||
      Deleted(:final chatId) ||
      Moved(:final chatId) => chatId,
      StateChanged(:final state) => state.id,
      ProjectSettingsChanged() || ProjectsChanged() => null,
    };
    if (_dropping.contains(chatId)) return true;
    final copy = _copies[chatId];
    if (copy == null) return false;
    if (event is Deleted) {
      copy.deleted = true;
      _save(copy);
      _tellDeleted(copy);
    } else {
      copy.edit(event is StateChanged ? event.state : null);
      // Written down once: which edit it was is nothing to a restart.
      if (copy.edits == 1) _save(copy);
      // What is listed of it is its head, and that it is in use.
      if (copy.edits > 1 && event is! StateChanged) return true;
    }
    _link.copiesChanged();
    return true;
  }

  void _tellDeleted(OfflineCopy copy) {
    if (!_link.online.contains(copy.deviceId)) return;
    unawaited(
      _link.send(copy.deviceId, SyncMessage.chatDelete(chatId: copy.state.id)),
    );
  }

  void _save(OfflineCopy copy) => _start(
    _ledger
        .write(copy)
        .catchError(
          (Object e) =>
              logFailure("sync", "${copy.state.id}'s copy was not noted", e),
        ),
  );

  /// A file of a copy, for the device whose chat it is.
  Future<Uint8List?> read(String peerId, String chatId, String path) async =>
      switch (this[chatId]) {
        final copy? when copy.deviceId == peerId => _folder(copy).read(path),
        _ => null,
      };

  ChatFolder _folder(OfflineCopy copy) =>
      _files.of(copy.state.id, project: copy.project);

  /// The settings a paired device's project has here, where any chat of it
  /// is kept.
  ProjectSettings? settingsOf(ProjectRef at) => switch (_anyIn(at)) {
    final copy? => _repo.projectSettings(copy.project),
    null => null,
  };

  /// Changes them until that device is back to hear of it: whether there were
  /// any to change.
  Future<bool> writeSettings(ProjectRef at, ProjectSettings to) async {
    final copy = _anyIn(at);
    if (copy == null) return false;
    await _takeSettings(copy.project, to);
    return true;
  }

  OfflineCopy? _anyIn(ProjectRef at) => kept
      .where((c) => c.deviceId == at.device && c.state.project == at.project)
      .firstOrNull;

  Future<void> _takeSettings(String project, ProjectSettings theirs) async {
    final settings = _repo.projectSettings(project);
    if (settings.takeNewer(theirs, yielding: true)) {
      await _link.writeProject(project, settings);
    }
  }

  Future<void> _sync(String peerId, String chatId) async {
    final copy = _copies[chatId];
    if (copy != null && (copy.deleted || copy.deviceId != peerId)) return;
    if (copy != null && copy.changed && _link.isBusy(chatId)) {
      unawaited(_link.idle(chatId).then((_) => refresh(peerId, chatId)));
      return;
    }
    if (copy == null && await _repo.isOwn(chatId)) return;
    final edits = copy?.edits;
    final sent = copy == null
        ? null
        : _Sent(
            await _folder(copy).index(),
            await _repo.readRecords(chatId),
            copy.lines,
          );
    final request = await _request(peerId, chatId, copy, sent);
    final answer = await _link.ask(peerId, request);
    if (answer == null || !identical(_copies[chatId], copy)) return;
    if (answer.resend) {
      copy?.lines = 0;
      return refresh(peerId, chatId);
    }
    if (!answer.ok) return;
    // Used meanwhile: what came of it has yet to go.
    if (copy?.edits != edits) return refresh(peerId, chatId);
    final SyncCopyIndex(:state, :meta) = answer;
    if (state == null || meta == null) return dropped(chatId);
    if (state.id != chatId) return;
    if (copy != null && state.project != copy.state.project) {
      // Merged, and in another place here from now on.
      await dropped(chatId);
      return refresh(peerId, chatId);
    }
    if (copy != null && sent != null) {
      copy._keepTo(answer.refused, sent);
      if (copy._is(answer, sent)) {
        if (answer.settings case final settings?) {
          await _takeSettings(copy.project, settings);
        }
        return;
      }
    }
    final kept =
        copy ?? OfflineCopy(deviceId: peerId, state: state, meta: meta);
    if (kept.changed) {
      // The mirror's again from here, so nothing is written under the files.
      kept.edits = 0;
      _link.copiesChanged();
    }
    if (!await _take(kept, state, meta, answer, sent)) {
      // As far as it got, or what it took would look added here.
      if (copy != null && identical(_copies[chatId], copy)) {
        await _ledger.write(copy);
      }
      return;
    }
    // Deleted or unpaired while it was being made.
    if (!_link.isHome(peerId, chatId) || !identical(_copies[chatId], copy)) {
      return _remove(kept);
    }
    if (isDeleted(chatId)) return;
    _copies[chatId] = kept;
    await _ledger.write(kept);
    await _repo.rewritten(chatId);
    _link.reload(chatId);
    _link.copiesChanged();
  }

  Future<SyncMessage Function(String requestId)> _request(
    String peerId,
    String chatId,
    OfflineCopy? copy,
    _Sent? sent,
  ) async {
    if (copy == null || sent == null) {
      return (id) => SyncMessage.copyRequest(
        requestId: id,
        chatId: chatId,
        byDefault: byDefault(),
      );
    }
    final folder = _folder(copy);
    final head = copy.changed ? await _repo.loadState(chatId) : null;
    final meta = copy.changed ? await _repo.loadMeta(chatId) : null;
    final settings = _repo.projectSettings(copy.project).shared;
    return (id) => SyncMessage.copyRequest(
      requestId: id,
      chatId: chatId,
      byDefault: byDefault(),
      fromLine: sent.lines,
      sharedHash: sent.lines == 0 ? null : ChatFiles.hashOfLog(sent.shared),
      records: sent.added.toList(),
      changes: [
        for (final change in copy.changesTo(sent.files))
          // Still there, if not as a file to send, is not deleted.
          if (change.now != null || !folder.holds(change.path)) change,
      ],
      title: head?.title == copy.state.title ? null : head?.title,
      pinned: head?.pinned == copy.state.pinned ? null : head?.pinned,
      meta: meta?.shared,
      project: copy.state.project,
      settings: settings,
    );
  }

  /// Make [copy] what its home device says it is, having been [sent] what
  /// was here; null where there was no copy yet. False where that device
  /// went, or the copy was taken up, before it was done.
  Future<bool> _take(
    OfflineCopy copy,
    ChatState state,
    ChatMeta meta,
    SyncCopyIndex answer,
    _Sent? sent,
  ) async {
    final files = answer.files;
    final chatId = state.id;
    final peerId = copy.deviceId;
    final folder = _folder(copy);
    bool isOver() =>
        !_link.online.contains(peerId) || isDeleted(chatId) || copy.changed;
    await _repo.saveCopy(state.copyWith(project: copy.project), meta);
    copy.agree(state, meta);
    if (answer.settings case final settings?) {
      await _takeSettings(copy.project, settings);
    }
    if (isOver()) return false;
    final log = [...?sent?.shared, ...answer.records];
    await folder.writeLog(log);
    copy.lines = log.length;
    final here = await folder.index();
    // Changed since it was sent, or nothing that could be: the next sync's.
    // Held but not listed is also the other of two names this disk takes for
    // one.
    bool isUnsent(String path) => switch (here[path]) {
      null => folder.holds(path) || sent?.files[path] != null,
      final hash =>
        sent != null &&
            (hash != sent.files[path] || hash == copy.refused[path]),
    };
    for (final path in {...copy.files.keys, ...here.keys}) {
      if (files.containsKey(path) || isUnsent(path)) continue;
      if (here.containsKey(path)) await folder.delete(path);
      copy.files.remove(path);
    }
    for (final MapEntry(key: path, value: hash) in files.entries) {
      if (!ChatFiles.isNameable(path)) continue;
      if (isUnsent(path)) {
        if (sent?.files[path] == hash) copy.files[path] = hash;
      } else if (here[path] != hash) {
        final bytes = hash == ChatFiles.emptyHash
            ? Uint8List(0)
            : await _link.fetch(peerId, chatId, path);
        if (isOver()) return false;
        // Gone since it was listed; the next listing says so.
        if (bytes == null) continue;
        try {
          await folder.write(path, bytes);
          copy.files[path] = await folder.hash(path) ?? hash;
        } on FileSystemException catch (e) {
          // A name this system has no way to write, say.
          logFailure("sync", "a file of $chatId could not be kept", e);
        }
      } else {
        copy.files[path] = hash;
      }
    }
    return !isOver();
  }
}
