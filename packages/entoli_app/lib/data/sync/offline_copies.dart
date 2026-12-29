import "dart:async";
import "dart:typed_data";

import "package:entoli_core/model/builtin_project.dart" show keepsOffline;
import "package:entoli_core/model/chat_log.dart" show ChatRecord;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project.dart"
    show ProjectRef, isProjectDirName;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sync/data_merge.dart" show WireFields;
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:file/file.dart";

import "copy_transfers.dart";
import "offline_copy.dart";
import "offline_link.dart";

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

  final bool Function() byDefault;

  final _copies = <String, OfflineCopy>{};

  /// The chats being deleted here alone, which is no deletion to pass on.
  final _dropping = <String>{};

  /// Per peer, the chats to bring up to date, where any are.
  final _waiting = <String, Set<String>>{};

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

  OfflineCopy? operator [](String chatId) =>
      _copies[chatId]?.deleted ?? true ? null : _copies[chatId];

  Iterable<OfflineCopy> get kept => _copies.values.where((c) => !c.deleted);

  bool isDeleted(String chatId) => _copies[chatId]?.deleted ?? false;

  /// Whether the copy is the chat, rather than its mirror.
  bool inUse(String chatId) => switch (this[chatId]) {
    final copy? => copy.changed || !_link.online.contains(copy.deviceId),
    null => false,
  };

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
      } finally {
        _link.transfers.end(chatId);
      }
    }
    _waiting.remove(peerId);
  }

  /// The chat is gone from its device, or is not to be kept: so is the copy.
  Future<void> dropped(String chatId) async {
    final copy = _copies.remove(chatId);
    if (copy != null) await _start(_remove(copy));
  }

  /// The same where [peerId] says so, of a chat of its own.
  Future<void> goneFrom(String peerId, String chatId) async {
    if (_copies[chatId]?.deviceId == peerId) await dropped(chatId);
  }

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
      if (copy.edits == 1) {
        // Written down once: which edit it was is nothing to a restart.
        _save(copy);
        // Its device may be here, as for a job that outlived its turn.
        refresh(copy.deviceId, copy.state.id);
      } else if (event is! StateChanged) {
        // What is listed of it is its head, and that it is in use.
        return true;
      }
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

  /// What the copy of [chatId] and its home device's log begin alike with.
  Future<List<ChatRecord>> sharedLog(String chatId) async {
    final copy = this[chatId];
    if (copy == null || copy.lines == 0) return const [];
    try {
      return (await _repo.readRecords(chatId)).take(copy.lines).toList();
    } on FileSystemException catch (e) {
      logFailure("sync", "the copy of $chatId could not be read", e);
      return const [];
    }
  }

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

  /// Changes them until that device is back to hear of it: whether it may.
  /// The copy's own file is merged key by key, as a change heard from the
  /// device is, so an older draft does not undo a newer value.
  Future<bool> writeSettings(ProjectRef at, ProjectSettings to) async {
    final copy = _anyIn(at);
    if (copy == null) return false;
    if (await _repo.mergeProjectSettings(
      copy.project,
      _repo.projectFieldsOf(to),
      localWins: false,
    )) {
      await _link.writeProject(
        copy.project,
        _repo.projectSettings(copy.project),
      );
    }
    return true;
  }

  OfflineCopy? _anyIn(ProjectRef at) => kept
      .where((c) => c.deviceId == at.device && c.state.project == at.project)
      .firstOrNull;

  /// The home's later changes to its project's settings are the copy's here;
  /// the copy's own stand where neither changed.
  Future<void> _takeSettings(String project, WireFields theirs) async {
    if (theirs.isEmpty) return;
    if (await _repo.mergeProjectSettings(project, theirs, localWins: false)) {
      await _link.writeProject(project, _repo.projectSettings(project));
    }
  }

  /// What [answer] says of the chat's project: its settings, and its
  /// instructions, which are that device's alone to change.
  Future<void> _takeProject(String project, SyncCopyIndex answer) async {
    await _takeSettings(project, answer.settings);
    if (answer.instructions case final instructions?) {
      try {
        await _repo.saveProjectInstructions(project, instructions);
      } on FileSystemException catch (e) {
        logFailure("sync", "a project's instructions could not be kept", e);
      }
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
        : SentCopy(
            copy,
            await _folder(copy).index(),
            await _repo.readRecords(chatId),
            meta: await _repo.metaFields(chatId),
            settings: _repo.projectFields(copy.project),
          );
    final request = await _request(chatId, sent);
    final answer = await _link.ask(peerId, request);
    if (answer == null || !identical(_copies[chatId], copy)) return;
    if (answer.resend) {
      copy?.lines = 0;
      return refresh(peerId, chatId);
    }
    if (!answer.ok) return;
    // Used meanwhile: what came of it has yet to go. Nothing may be awaited
    // from here to where its edits are cleared, or one made then is lost.
    if (copy?.edits != edits) return refresh(peerId, chatId);
    final SyncCopyIndex(:state) = answer;
    if (state != null && state.id != chatId) return;
    sent?.noteRefused(answer.refused);
    if (state == null || !keepsOffline(state.project)) {
      return _letGo(chatId, sent);
    }
    if (copy != null && state.project != copy.state.project) {
      // Merged, and in another place here from now on, unless it had to stay.
      await _letGo(chatId, sent);
      if (_copies[chatId] == null) refresh(peerId, chatId);
      return;
    }
    if (copy != null && sent!.matches(answer)) {
      return _takeProject(copy.project, answer);
    }
    final kept = copy ?? OfflineCopy(deviceId: peerId, state: state);
    if (kept.changed) {
      // The mirror's again from here, so nothing is written under the files.
      kept.edits = 0;
      _link.copiesChanged();
    }
    if (!await _take(kept, answer, sent)) {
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

  /// The copy, merged, goes, unless it has files its home device could not
  /// write, being all there is of them.
  Future<void> _letGo(String chatId, SentCopy? sent) async {
    if (sent == null || sent.copy.refused.isEmpty) return dropped(chatId);
    sent.noteMerged();
    _link.copiesChanged();
    await _ledger.write(sent.copy);
    _link.reload(chatId);
  }

  Future<SyncMessage Function(String requestId)> _request(
    String chatId,
    SentCopy? sent,
  ) async {
    if (sent == null) {
      return (id) => SyncMessage.copyRequest(
        requestId: id,
        chatId: chatId,
        byDefault: byDefault(),
      );
    }
    final copy = sent.copy;
    final folder = _folder(copy);
    final head = copy.changed ? await _repo.loadState(chatId) : null;
    final changes = [
      for (final change in copy.changesTo(sent.files))
        // Still there, if not as a file to send, is not deleted.
        if (change.now != null || !folder.holds(change.path)) change,
    ];
    if (copy.changed || changes.isNotEmpty) {
      _link.transfers.start(
        chatId,
        TransferDirection.upload,
        folder.sizes([
          for (final change in changes)
            if (change.now != null) change.path,
        ]),
      );
    }
    return (id) => SyncMessage.copyRequest(
      requestId: id,
      chatId: chatId,
      byDefault: byDefault(),
      fromLine: sent.lines,
      sharedHash: sent.lines == 0 ? null : ChatFiles.hashOfLog(sent.shared),
      records: sent.added.toList(),
      changes: changes,
      title: head?.title == copy.state.title ? null : head?.title,
      pinned: head?.pinned == copy.state.pinned ? null : head?.pinned,
      // The copy's settings are an offer when it changed, and its project's
      // always, as they are written here without the copy being edited.
      meta: copy.changed ? sent.meta : const {},
      project: copy.state.project,
      settings: sent.settings,
    );
  }

  /// Make [copy] what its home device says it is, having been [sent] what
  /// was here; null where there was no copy yet. False where that device
  /// went, or the copy was taken up, before it was done.
  Future<bool> _take(
    OfflineCopy copy,
    SyncCopyIndex answer,
    SentCopy? sent,
  ) async {
    final state = answer.state!;
    final chatId = state.id;
    final folder = _folder(copy);
    bool isOver() =>
        !_link.online.contains(copy.deviceId) ||
        isDeleted(chatId) ||
        copy.changed;
    await _repo.saveCopy(state.copyWith(project: copy.project), answer.meta);
    copy.agree(state);
    await _takeProject(copy.project, answer);
    if (isOver()) return false;
    final log = [...?sent?.shared, ...answer.records];
    await folder.writeLog(log);
    copy.lines = log.length;
    return _Taking(
      copy,
      folder,
      _link,
      sent: sent?.files,
      here: await folder.index(),
      isOver: isOver,
    ).take(answer.files, answer.sizes);
  }
}

class _Taking {
  _Taking(
    this._copy,
    this._folder,
    this._link, {
    required this.sent,
    required this.here,
    required this.isOver,
  });

  final OfflineCopy _copy;
  final ChatFolder _folder;
  final OfflineLink _link;

  /// Each file's hash as that device was sent it, null where there was no
  /// copy yet, and as it is now.
  final Map<String, String>? sent;
  final Map<String, String> here;

  /// Whether the device went, or the copy was taken up.
  final bool Function() isOver;

  /// [files] by their hashes, of these [sizes]. False where it was over
  /// before it was done.
  Future<bool> take(Map<String, String> files, Map<String, int> sizes) async {
    await _removeAllBut(files);
    final nameable = {...files}
      ..removeWhere((path, _) => !ChatFiles.isNameable(path));
    final toFetch = {
      for (final MapEntry(key: path, value: hash) in nameable.entries)
        // A size not said is a byte, so that its file counts for something.
        if (hash != ChatFiles.emptyHash &&
            here[path] != hash &&
            !_isUnsent(path))
          path: sizes[path] ?? 1,
    };
    if (toFetch.isNotEmpty) {
      _link.transfers.start(
        _copy.state.id,
        TransferDirection.download,
        toFetch,
      );
    }
    for (final MapEntry(key: path, value: hash) in nameable.entries) {
      if (isOver()) return false;
      await _takeFile(path, hash);
    }
    return !isOver();
  }

  /// Changed since it was sent, or nothing that could be: the next sync's.
  /// Held but not listed is also the other of two names this disk takes for
  /// one.
  bool _isUnsent(String path) => switch (here[path]) {
    null => _folder.holds(path) || sent?[path] != null,
    final hash =>
      sent != null && (hash != sent![path] || hash == _copy.refused[path]),
  };

  Future<void> _removeAllBut(Map<String, String> files) async {
    for (final path in {..._copy.files.keys, ...here.keys}) {
      if (files.containsKey(path) || _isUnsent(path)) continue;
      if (here.containsKey(path)) await _folder.delete(path);
      _copy.files.remove(path);
    }
  }

  Future<void> _takeFile(String path, String hash) async {
    if (_isUnsent(path)) {
      if (sent?[path] == hash) _copy.files[path] = hash;
      return;
    }
    if (here[path] == hash) {
      _copy.files[path] = hash;
      return;
    }
    final bytes = hash == ChatFiles.emptyHash
        ? Uint8List(0)
        : await _link.fetch(_copy.deviceId, _copy.state.id, path);
    // Gone since it was listed; the next listing says so.
    if (bytes == null || isOver()) return;
    try {
      await _folder.write(path, bytes);
      _copy.files[path] = await _folder.hash(path) ?? hash;
    } on FileSystemException catch (e) {
      // A name this system has no way to write, say.
      logFailure("sync", "a file of ${_copy.state.id} could not be kept", e);
    }
  }
}
