import "dart:convert";

import "package:entoli_core/model/chat_store.dart" show resourceName;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart" show RenameWriter;
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;

import "../providers.dart" show appConfigProvider;

/// The new-chat screen's draft: `<dataDir>/state.json`, with the same `draft`
/// keys a chat's own state holds, and any files it carries beside it. There is
/// no chat yet for it to live in.
class NewChatDraftStore {
  NewChatDraftStore(this._config) : _write = RenameWriter(_config.fs);

  final AppConfig _config;
  final RenameWriter _write;
  final _saves = KeyedQueue();

  Future<Draft?> load() async {
    await _saves.done;
    final file = _config.fs.file(_config.appStateFile);
    if (!file.existsSync()) return null;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, dynamic>) return null;
      final text = json["draft"] as String? ?? "";
      final files = [
        for (final entry in (json["draftFiles"] as List<dynamic>? ?? const []))
          DraftFile.fromJson(entry as Map<String, dynamic>),
      ];
      final attachments = await Future.wait([
        for (final f in files)
          () async {
            final stored = _config.fs.file(
              p.join(_config.appStateResourcesDir, p.basename(f.resource)),
            );
            if (!stored.existsSync()) return null;
            return Attachment(
              filename: f.filename,
              mimeType: f.mimeType,
              bytes: await stored.readAsBytes(),
            );
          }(),
      ]);
      final loaded = (text: text, attachments: attachments.nonNulls.toList());
      if (loaded.text.isEmpty && loaded.attachments.isEmpty) return null;
      return loaded;
    } catch (e) {
      logFailure("draft", "the new-chat draft could not be read", e);
      return null;
    }
  }

  Future<void> save(Draft draft) => _saves.run("new-chat", () async {
    final old = await _storedFiles();
    final (:text, :attachments) = draft;
    if (text.isEmpty && attachments.isEmpty) {
      final file = _config.fs.file(_config.appStateFile);
      if (file.existsSync()) await file.delete();
      await _deleteResources(old, const {});
      return;
    }
    final files = <DraftFile>[];
    try {
      if (attachments.isNotEmpty) {
        final dir = _config.fs.directory(_config.appStateResourcesDir);
        await dir.create(recursive: true);
        for (final a in attachments) {
          final resource = resourceName(a.filename);
          await _config.fs
              .file(p.join(dir.path, resource))
              .writeAsBytes(a.bytes);
          files.add(
            DraftFile(
              resource: resource,
              filename: a.filename,
              mimeType: a.mimeType,
            ),
          );
        }
      }
      await _write.write(
        _config.appStateFile,
        jsonEncode({
          "draft": text,
          "draftFiles": [for (final f in files) f.toJson()],
        }),
      );
    } catch (e) {
      await _deleteResources(files, const {});
      logFailure("draft", "the new-chat draft could not be saved", e);
      return;
    }
    await _deleteResources(old, {for (final f in files) f.resource});
  });

  Future<List<DraftFile>> _storedFiles() async {
    final file = _config.fs.file(_config.appStateFile);
    if (!file.existsSync()) return const [];
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, dynamic>) return const [];
      return [
        for (final entry in (json["draftFiles"] as List<dynamic>? ?? const []))
          DraftFile.fromJson(entry as Map<String, dynamic>),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _deleteResources(List<DraftFile> files, Set<String> keep) async {
    final dir = p.join(_config.appStateResourcesDir);
    for (final f in files) {
      if (keep.contains(f.resource)) continue;
      final file = _config.fs.file(p.join(dir, p.basename(f.resource)));
      try {
        if (file.existsSync()) await file.delete();
      } catch (e) {
        logFailure("draft", "could not remove a new-chat draft file", e);
      }
    }
  }
}

final newChatDraftStoreProvider = Provider(
  (ref) => NewChatDraftStore(ref.watch(appConfigProvider)),
);
