import "dart:typed_data";

import "package:uuid/uuid.dart";

import "chat_log.dart";
import "models.dart";

/// Persistent on-disk store for chats: `state.json` and `conv.jsonl` under the
/// data directory.
abstract class ChatStore {
  /// Every chat, in every project; each says which it is in.
  Future<List<ChatState>> list();

  Future<Chat> load(String id);

  /// The chat's head without its conversation; [load] reads this and the log
  /// together.
  Future<ChatState?> loadState(String id);

  /// The chat's raw log, in order; the sync layer streams these to mirrors, which
  /// run their own replay.
  Future<List<ChatRecord>> readRecords(String chatId);

  /// The transcript of the sub-agent [callId] spawned, as written; empty where
  /// there is none.
  Future<List<ChatRecord>> readSubAgentRecords(String chatId, String callId);

  Future<void> appendSubAgentRecords(
    String chatId,
    String agentId,
    List<ChatRecord> records,
  );

  /// The projects that exist, by name, sorted; the default project is not one of
  /// them, it is `null` and always there.
  Future<List<String>> listProjects();

  /// Which project a chat's files are in — the default one when it has none, which
  /// is also what an unknown id answers.
  Future<String?> projectOf(String chatId);

  Future<void> createProject(String name);

  Future<void> deleteProject(String name);

  /// Move a chat, its conversation, its resources and its own workspace into
  /// [project]; null for the default one.
  Future<void> moveChat(String chatId, String? project);

  /// Take in chat [chatId] of the data directory at [dataDir] as a new chat in
  /// [project], under a new id, marked imported; moves rather than copies.
  Future<String> importChat(String dataDir, String chatId, {String? project});

  /// Add to the chat's log; records are appended and never rewritten, so a turn
  /// killed halfway keeps everything that had already happened.
  Future<void> append(String chatId, List<ChatRecord> records);

  /// Write the chat's log anew, in place of what it held: the copy kept of
  /// another device's, made what its home device says it is. Not an edit of the
  /// chat, and reported as one by nothing.
  ///
  /// [project] is where the chat is: a copy kept of a paired device's chat is
  /// filed under its device's project, which a chat here that took its id
  /// would otherwise answer for.
  Future<void> rewriteLog(
    String chatId,
    Iterable<ChatRecord> records, {
    required String? project,
  });

  /// Write `state.json`, creating the chat's directories.
  Future<void> saveState(ChatState state);

  /// Write `state.json` as [change] makes it of what is saved; a chat's saves,
  /// moves and delete take turns, so none lands between the read and the write.
  Future<ChatState?> updateState(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  );

  Future<void> delete(String id);

  /// Save an attachment's bytes under `resources/` and return the unique name they
  /// were stored under.
  Future<String> saveResource(String chatId, String filename, Uint8List bytes);

  /// Read back what [saveResource] stored; null once the file is gone.
  Future<Uint8List?> readResource(String chatId, String resource);

  /// Remove what [saveResource] stored; nothing where it is already gone.
  Future<void> deleteResource(String chatId, String resource);

  /// Save a composer draft file under the chat's `draft/` and return its unique
  /// name; null where the chat is gone.
  Future<String?> saveDraftResource(
    String chatId,
    String filename,
    Uint8List bytes,
  );

  /// Read back what [saveDraftResource] stored; null once the file is gone.
  Future<Uint8List?> readDraftResource(String chatId, String resource);

  /// Remove what [saveDraftResource] stored; nothing where it is already gone.
  Future<void> deleteDraftResource(String chatId, String resource);

  /// Make `resources/` read-only, for a chat whose attachments were saved before
  /// the directory was locked.
  Future<void> lockResources(String chatId);

  /// Copy a workspace directory (or a file standing for its parent) into a
  /// new `artifacts/<id>/` and return the generated id; [sourceDir] is an
  /// absolute path the caller has resolved.
  Future<String> createArtifact(
    String chatId,
    String sourceDir,
    String entryFile, {
    String? project,
  });

  /// Replace the contents of an existing `artifacts/<id>/` with the files at
  /// [sourceDir].
  Future<void> updateArtifact(
    String chatId,
    String artifactId,
    String sourceDir,
    String entryFile, {
    String? project,
  });

  /// The whole artifact as one zip, entries relative to the artifact's root; null
  /// where it is not there.
  Future<Uint8List?> readArtifactZip(
    String chatId,
    String artifactId, {
    String? project,
  });

  /// The artifact's directory, whether or not it exists, for serving over HTTP.
  Future<String> artifactPath(
    String chatId,
    String artifactId, {
    String? project,
  });

  /// The chat's `PLAN.md`, out of its workspace; null where there is none.
  Future<String?> readPlan(String chatId);

  /// Read a staged skill package out of `skill-installs/<installId>/`; null once
  /// the chat and its staging are gone.
  Future<Uint8List?> readSkillInstall(String chatId, String installId);

  Future<CardStates> loadCardStates(String chatId);

  Future<void> saveCardStates(String chatId, CardStates states);

  /// What each of the chat's conversations had unheard, by [ConversationRef.key]:
  /// `inbox.json`; empty where there is none.
  Future<Map<String, List<Object?>>> loadUnheard(String chatId);

  /// Keep [unheard], as [loadUnheard] reads it; none removes the file.
  Future<void> saveUnheard(String chatId, Map<String, List<Object?>> unheard);
}

/// What [ChatStore.saveResource] stores an attachment under: unique, and safe to
/// be one, since the disk store writes it as a path.
String resourceName(String filename) {
  var safe = filename.replaceAll(RegExp(r"[^A-Za-z0-9._-]"), "_");
  safe = safe.replaceAll(RegExp(r"\.{2,}"), ".");
  if (safe.startsWith(".")) safe = safe.substring(1);
  return "${const Uuid().v4()}-$safe";
}

/// The name [resourceName] made [resource] from, without the unique prefix.
String attachmentFilename(String resource) {
  final unique = RegExp(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-",
  ).firstMatch(resource);
  return unique == null ? resource : resource.substring(unique.end);
}
