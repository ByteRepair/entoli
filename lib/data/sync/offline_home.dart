import "dart:async";
import "dart:typed_data";

import "package:entoli_core/model/builtin_project.dart" show keepsOffline;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:file/file.dart" show FileSystemException;

import "keyed_queue.dart";
import "offline_link.dart";

/// This device's chats, as its peers keep copies of them: what each copy
/// added while it was apart is merged here, the one place it is, and the
/// result is what the peer's copy becomes.
class OfflineHome {
  OfflineHome(
    this._repo,
    this._files,
    this._link, {
    required this.maxByDefault,
  });

  /// The bytes a chat may come to, files and all, and still be kept by a
  /// device it does not tell to.
  final int maxByDefault;

  final ChatRepository _repo;
  final ChatFiles _files;
  final OfflineLink _link;

  /// The chats each peer keeps.
  final _kept = <String, Set<String>>{};

  /// The peers to tell of each chat once the turn running in it is over.
  final _untold = <String, Set<String>>{};

  /// Two devices' copies of a chat are merged one at a time.
  final _merges = KeyedQueue();

  /// Every peer is gone: once nothing of theirs is still being written.
  Future<void> settled() => _merges.done;

  Future<void> serve(String peerId, SyncCopyRequest request) =>
      _merges.run(request.chatId, () async {
        SyncMessage answer;
        try {
          answer = await _answer(peerId, request);
        } catch (e) {
          logFailure("sync", "merging $peerId's copy of ${request.chatId}", e);
          answer = _refusal(request);
        }
        await _link.send(peerId, answer);
      });

  /// A file of a chat [peerId] keeps.
  Future<Uint8List?> read(String peerId, String chatId, String path) async =>
      _kept[peerId]?.contains(chatId) ?? false
      ? (await _folder(chatId)).read(path)
      : null;

  /// Tells whoever keeps a chat that it changed.
  void heard(RepoEvent event) {
    switch (event) {
      case Appended(:final chatId) || CardStatesChanged(:final chatId):
        _stale(chatId);
      case StateChanged(:final state):
        _stale(state.id);
      // Either may be what says whether to keep it.
      case MetaChanged(:final chatId) || Moved(:final chatId):
        _stale(chatId, everyone: true);
      case Deleted(:final chatId):
        for (final kept in _kept.values) {
          kept.remove(chatId);
        }
      case ProjectSettingsChanged(:final project):
        unawaited(_projectStale(project));
      case ProjectsChanged():
        break;
    }
  }

  /// Any one of a project's chats brings its settings along.
  Future<void> _projectStale(String? project) async {
    for (final MapEntry(key: peerId, value: chats) in [..._kept.entries]) {
      for (final chatId in [...chats]) {
        if (await _repo.projectOf(chatId) != project) continue;
        _tell(peerId, chatId);
        break;
      }
    }
  }

  /// [peerId] is up, and asks by itself only for what it keeps already or
  /// keeps by default.
  Future<void> greet(String peerId, List<ChatState> chats) async {
    for (final chat in chats) {
      if ((await _repo.loadMeta(chat.id)).keepOffline ?? false) {
        _tell(peerId, chat.id);
      }
    }
  }

  void gone(String peerId) => _kept.remove(peerId);

  void _stale(String chatId, {bool everyone = false}) {
    for (final peerId in _link.online) {
      if (everyone || (_kept[peerId]?.contains(chatId) ?? false)) {
        _tell(peerId, chatId);
      }
    }
  }

  /// Has [peerId] ask for [chatId], once no turn is running in it.
  void _tell(String peerId, String chatId) {
    if (!_link.isBusy(chatId)) {
      unawaited(_link.send(peerId, SyncMessage.copyStale(chatId: chatId)));
    } else if (_untold[chatId] case final peers?) {
      peers.add(peerId);
    } else {
      _untold[chatId] = {peerId};
      unawaited(_link.idle(chatId).then((_) => _tellAll(chatId)));
    }
  }

  void _tellAll(String chatId) {
    for (final peerId in _untold.remove(chatId) ?? const <String>{}) {
      _tell(peerId, chatId);
    }
  }

  Future<ChatFolder> _folder(String chatId) async =>
      _files.of(chatId, project: await _repo.projectOf(chatId));

  SyncMessage _refusal(SyncCopyRequest request) =>
      SyncMessage.copyIndex(requestId: request.requestId, ok: false);

  Future<SyncMessage> _answer(String peerId, SyncCopyRequest request) async {
    final chatId = request.chatId;
    // Another device's chat, kept here too: only its home answers for it.
    if (await _repo.isCopy(chatId)) {
      return _refusal(request);
    }
    final none = SyncCopyIndex(requestId: request.requestId);
    if (await _repo.loadState(chatId) == null) return none;
    if (request.settings case final settings?) {
      await _mergeSettings(request.project, settings);
    }
    final folder = await _folder(chatId);
    final adds = request.addsSomething;
    if (!adds && !await _keeps(peerId, request, folder)) return none;
    var log = await _repo.readRecords(chatId);
    if (!request.begins(log)) {
      return SyncMessage.copyIndex(
        requestId: request.requestId,
        ok: false,
        resend: true,
      );
    }
    var refused = const <String>[];
    if (adds) {
      final merged = await _merge(peerId, request, folder);
      if (merged == null) {
        _tell(peerId, chatId);
        return _refusal(request);
      }
      refused = merged;
      if (!await _keeps(peerId, request, folder)) {
        return none.copyWith(refused: refused);
      }
      log = await _repo.readRecords(chatId);
    }
    final files = await folder.files();
    return SyncMessage.copyIndex(
      requestId: request.requestId,
      state: await _repo.loadState(chatId),
      meta: await _repo.loadMeta(chatId),
      settings: _repo.projectSettings(folder.project).shared,
      instructions: await _repo.projectInstructions(folder.project),
      records: log.skip(request.fromLine).toList(),
      files: files.map((path, file) => MapEntry(path, file.hash)),
      sizes: files.map((path, file) => MapEntry(path, file.size)),
      refused: refused,
    );
  }

  /// Whether [peerId] is to keep the chat, noted.
  Future<bool> _keeps(
    String peerId,
    SyncCopyRequest request,
    ChatFolder folder,
  ) async {
    final meta = await _repo.loadMeta(request.chatId);
    final keeps =
        keepsOffline(folder.project) &&
        (meta.keepOffline ??
            (request.byDefault && !await folder.exceeds(maxByDefault)));
    if (keeps) {
      (_kept[peerId] ??= {}).add(request.chatId);
    } else {
      _kept[peerId]?.remove(request.chatId);
    }
    return keeps;
  }

  /// The project may be gone, or no longer the chat's.
  Future<void> _mergeSettings(String? project, ProjectSettings theirs) async {
    if (!await _repo.isProject(project)) return;
    final ours = _repo.projectSettings(project);
    if (ours.takeNewer(theirs)) await _link.writeProject(project, ours);
  }

  /// The files this device has no way to write, or null where a turn is
  /// running, which is over before the conversation is merged.
  Future<List<String>?> _merge(
    String peerId,
    SyncCopyRequest request,
    ChatFolder folder,
  ) async {
    final chatId = request.chatId;
    if (_link.isBusy(chatId)) return null;
    final refused = <String>[];
    for (final change in request.changes) {
      if (ChatFiles.isHomeOwned(change.path)) continue;
      try {
        await _take(peerId, chatId, change, folder);
      } on FileSystemException catch (e) {
        logFailure("sync", "a file of $peerId's copy of $chatId", e);
        refused.add(change.path);
      }
    }
    // One may have started while the files came.
    if (_link.isBusy(chatId)) return null;
    if (request.records.isNotEmpty) {
      final ours = await _repo.readRecords(chatId);
      await _repo.merge(chatId, [
        ...ours.take(request.fromLine),
        ...request.records,
      ]);
    }
    if (request.meta case final meta?) {
      final ours = await _repo.loadMeta(chatId);
      if (ours.takeNewer(meta)) await _repo.saveMeta(chatId, ours);
    }
    final state = await _repo.loadState(chatId);
    if (state == null) return refused;
    await _repo.saveState(
      state.copyWith(
        title: request.title ?? state.title,
        pinned: request.pinned ?? state.pinned,
        updatedAt: DateTime.now(),
      ),
    );
    _link.reload(chatId);
    return refused;
  }

  /// One file's change, where this device's is what the copy's was made
  /// from. Where it has moved on too, both are kept in the workspace, and
  /// this device's in the chat's own files; a deletion gives way to an edit.
  Future<void> _take(
    String peerId,
    String chatId,
    SyncFileChange change,
    ChatFolder folder,
  ) async {
    final SyncFileChange(:path, :was, :now) = change;
    final here = await folder.hash(path);
    if (here == now) return;
    if (now == null) {
      if (here == was) await folder.delete(path);
    } else if (here == null || here == was) {
      await folder.write(path, await _fetch(peerId, chatId, change));
    } else if (path.startsWith("workspace/")) {
      await folder.write(
        ChatFolder.besides(path, now),
        await _fetch(peerId, chatId, change),
      );
    }
  }

  Future<Uint8List> _fetch(
    String peerId,
    String chatId,
    SyncFileChange change,
  ) async {
    if (change.now == ChatFiles.emptyHash) return Uint8List(0);
    final bytes = await _link.fetch(peerId, chatId, change.path);
    // Gone since it was listed, or the peer is, which asks again when back.
    if (bytes == null) {
      throw _link.online.contains(peerId)
          ? FileSystemException("no longer there", change.path)
          : StateError("$peerId went");
    }
    return bytes;
  }
}

extension on SyncCopyRequest {
  bool get addsSomething =>
      records.isNotEmpty ||
      changes.isNotEmpty ||
      title != null ||
      pinned != null ||
      meta != null;

  /// Whether [log] begins with what the copy says the two share.
  bool begins(List<ChatRecord> log) =>
      fromLine == 0 ||
      fromLine <= log.length &&
          ChatFiles.hashOfLog(log.take(fromLine)) == sharedHash;
}
