import "dart:convert";

import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart" show RenameWriter;
import "package:entoli_core/model/draft_files.dart";
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart" show appConfigProvider;

/// The new-chat screen's draft: `<dataDir>/state.json`, with the same `draft`
/// keys a chat's own state holds, and any files it carries beside it. There is
/// no chat yet for it to live in.
class NewChatDraftStore {
  NewChatDraftStore(this._config)
    : _write = RenameWriter(_config.fs),
      _files = DraftFiles(_config.fs, _config.appStateResourcesDir);

  final AppConfig _config;
  final RenameWriter _write;
  final DraftFiles _files;
  final _saves = KeyedQueue();

  static const _draftKey = "draft";
  static const _filesKey = "draftFiles";
  static const _key = "new-chat";

  Future<Draft?> load() => _saves.run(_key, () async {
    final json = await _read();
    if (json == null) return null;
    final text = json[_draftKey] as String? ?? "";
    final attachments = <Attachment>[];
    for (final f in _filesIn(json)) {
      try {
        final attachment = await _files.read(f);
        if (attachment != null) attachments.add(attachment);
      } catch (e) {
        logFailure("draft", "a new-chat draft file could not be read", e);
      }
    }
    final draft = (text: text, attachments: attachments);
    return draftIsEmpty(draft) ? null : draft;
  });

  Future<void> save(Draft draft) => _saves.run(_key, () async {
    final json = await _read() ?? <String, dynamic>{};
    final old = _filesIn(json);
    final (:text, :attachments) = draft;
    final written = <DraftFile>[];
    try {
      for (final a in attachments) {
        final resource = await _files.save(a.filename, a.bytes);
        written.add(
          DraftFile(
            resource: resource,
            filename: a.filename,
            mimeType: a.mimeType,
          ),
        );
      }
      final next = {...json};
      if (draftIsEmpty(draft)) {
        next.remove(_draftKey);
        next.remove(_filesKey);
      } else {
        next[_draftKey] = text;
        next[_filesKey] = [for (final f in written) f.toJson()];
      }
      final file = _config.fs.file(_config.appStateFile);
      if (next.isEmpty) {
        if (file.existsSync()) await file.delete();
      } else {
        await _write.write(_config.appStateFile, jsonEncode(next));
      }
    } catch (_) {
      await _drop(written);
      rethrow;
    }
    final keep = {for (final f in written) f.resource};
    await _drop([
      for (final f in old)
        if (!keep.contains(f.resource)) f,
    ]);
  });

  /// Wait for the draft writes queued so far, so a teardown can let them land.
  Future<void> flush() => _saves.done;

  /// The state file, or null where it is missing or not a JSON object.
  Future<Map<String, dynamic>?> _read() async {
    final file = _config.fs.file(_config.appStateFile);
    if (!file.existsSync()) return null;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is Map<String, dynamic>) return json;
      logFailure("draft", "the new-chat state file is not a JSON object");
    } catch (e) {
      logFailure("draft", "the new-chat state file could not be read", e);
    }
    return null;
  }

  /// The draft files [json] names, skipping any entry that does not parse.
  List<DraftFile> _filesIn(Map<String, dynamic> json) {
    final entries = json[_filesKey];
    if (entries is! List) return const [];
    final files = <DraftFile>[];
    for (final entry in entries) {
      try {
        files.add(DraftFile.fromJson(entry as Map<String, dynamic>));
      } catch (e) {
        logFailure("draft", "a new-chat draft file entry could not be read", e);
      }
    }
    return files;
  }

  Future<void> _drop(List<DraftFile> files) async {
    for (final f in files) {
      try {
        await _files.delete(f);
      } catch (e) {
        logFailure("draft", "could not remove a new-chat draft file", e);
      }
    }
  }
}

final newChatDraftStoreProvider = Provider(
  (ref) => NewChatDraftStore(ref.watch(appConfigProvider)),
);
