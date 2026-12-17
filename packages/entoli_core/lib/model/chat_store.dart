import "dart:typed_data";

import "package:uuid/uuid.dart";

import "chat_log.dart";
import "chat_meta.dart";
import "models.dart";

/// Persistent on-disk store for chats. Implements `state.json` + `conv.jsonl`
/// layout under the data directory.
abstract class ChatStore {
  /// Every chat, in every project. Each one says which it is in, so the UI can
  /// show one project's without asking again.
  Future<List<ChatState>> list();

  Future<Chat> load(String id);

  /// The chat's head without its conversation. [load] reads this and the log
  /// together; the sync layer wants them separately, since it sends the raw
  /// records on and has no use for the replay between them.
  Future<ChatState?> loadState(String id);

  /// The chat's raw log, in order — what [load] replays through `chatFrom`
  /// and discards. The sync layer streams these to mirrors, which run their
  /// own replay.
  Future<List<ChatRecord>> readRecords(String chatId);

  /// The transcript of the sub-agent [callId] spawned, as written. Empty
  /// where there is none.
  Future<List<ChatRecord>> readSubAgentRecords(String chatId, String callId);

  /// Add to sub-agent [agentId]'s transcript in [chatId].
  Future<void> appendSubAgentRecords(
    String chatId,
    String agentId,
    List<ChatRecord> records,
  );

  /// The projects that exist, by name, sorted. The default project is not one
  /// of them: it is `null`, and it is always there.
  Future<List<String>> listProjects();

  /// Which project a chat's files are in — the default one when it has none,
  /// which is also what an id nothing has been written under answers.
  Future<String?> projectOf(String chatId);

  Future<void> createProject(String name);

  /// Delete a project, its chats and its shared workspace.
  Future<void> deleteProject(String name);

  /// Move a chat, its conversation, its resources and its own workspace into
  /// [project] — null for the default one.
  Future<void> moveChat(String chatId, String? project);

  /// Take in chat [chatId] of the data directory at [dataDir] — a shared
  /// chat unpacked there, in its default project — as a new chat in
  /// [project]: under a new id, its workspace with it, marked imported.
  /// Moves rather than copies where it can. Answers the new id.
  Future<String> importChat(String dataDir, String chatId, {String? project});

  /// Add to the chat's log. The only way a conversation is written: records are
  /// appended and never rewritten, so a turn killed halfway keeps everything
  /// that had already happened. There is deliberately no whole-log write to go
  /// with it — one would be the truncation the format exists to avoid, and a
  /// conversation held in memory is `append(id, recordsOf(messages))`.
  Future<void> append(String chatId, List<ChatRecord> records);

  /// Write `state.json`, creating the chat's directories. Everything else about
  /// a chat is written by something that has already been through here.
  Future<void> saveState(ChatState state);

  /// Write `state.json` as [change] makes it of what is saved, null where the
  /// chat has none, and answer what was written: nothing where [change] answers
  /// null. A chat's saves, moves and delete take turns, so none lands between
  /// the read and the write.
  Future<ChatState?> updateState(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  );

  Future<void> delete(String id);

  /// Save an attachment's bytes under `resources/` and return the name they
  /// were stored under — unique, so two turns can attach the same filename.
  Future<String> saveResource(String chatId, String filename, Uint8List bytes);

  /// Read back what [saveResource] stored. Null once the file is gone.
  Future<Uint8List?> readResource(String chatId, String resource);

  /// Remove what [saveResource] stored. Nothing where it is already gone.
  Future<void> deleteResource(String chatId, String resource);

  /// Make `resources/` read-only, as [saveResource] leaves it: for a chat
  /// whose attachments were saved before the directory was locked.
  Future<void> lockResources(String chatId);

  /// Copy a workspace directory (or a single file's parent) into a new
  /// `artifacts/<id>/` and return the generated id. The [sourceDir] is an
  /// absolute path already resolved by the caller — the backend resolves
  /// `project:` prefixes and workspace paths before reaching here. The base
  /// stylesheet is injected into [entryFile] in the copy at publish time, so
  /// every reader of the artifact sees the styled page and the desktop
  /// opener can open the file itself.
  Future<String> createArtifact(
    String chatId,
    String sourceDir,
    String entryFile, {
    String? project,
  });

  /// Replace the contents of an existing `artifacts/<id>/` with the files at
  /// [sourceDir]. Used when the model re-publishes with an `artifact_id`.
  Future<void> updateArtifact(
    String chatId,
    String artifactId,
    String sourceDir,
    String entryFile, {
    String? project,
  });

  /// The whole artifact as one zip, entries named relative to the artifact's
  /// own root. Null where the artifact is not there. What a mirror fetches
  /// when its user opens an artifact whose files live on the home device.
  Future<Uint8List?> readArtifactZip(
    String chatId,
    String artifactId, {
    String? project,
  });

  /// The artifact's directory, for building a `file://` URL or serving over
  /// HTTP. Returns the path whether or not the directory exists.
  Future<String> artifactPath(
    String chatId,
    String artifactId, {
    String? project,
  });

  /// The chat's `PLAN.md`, out of its workspace. Null where there is none.
  /// What the plan card and page read, here and on a mirror.
  Future<String?> readPlan(String chatId);

  /// Read a staged skill package out of `skill-installs/<installId>/`. Null
  /// once the chat (and its staging) is gone.
  Future<Uint8List?> readSkillInstall(String chatId, String installId);

  Future<ChatMeta> loadMeta(String chatId);

  Future<void> saveMeta(String chatId, ChatMeta meta);

  Future<CardStates> loadCardStates(String chatId);

  Future<void> saveCardStates(String chatId, CardStates states);

  /// What each of the chat's conversations had unheard, by
  /// [ConversationRef.key]: `inbox.json`. Empty where there is none.
  Future<Map<String, List<Object?>>> loadUnheard(String chatId);

  /// Keep [unheard], as [loadUnheard] reads it; none removes the file.
  Future<void> saveUnheard(String chatId, Map<String, List<Object?>> unheard);
}

/// What [ChatStore.saveResource] stores an attachment under: unique, so two
/// turns can attach the same filename, and safe to be one — the disk store
/// writes it as a path, and both stores answer [ChatStore.readResource] with
/// the name they gave out.
String resourceName(String filename) {
  var safe = filename.replaceAll(RegExp(r"[^A-Za-z0-9._-]"), "_");
  safe = safe.replaceAll(RegExp(r"\.{2,}"), ".");
  if (safe.startsWith(".")) safe = safe.substring(1);
  return "${const Uuid().v4()}-$safe";
}

/// The name [resourceName] made [resource] from, without the prefix that
/// made it unique: what a copy of it is called.
String attachmentFilename(String resource) {
  final unique = RegExp(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-",
  ).firstMatch(resource);
  return unique == null ? resource : resource.substring(unique.end);
}
