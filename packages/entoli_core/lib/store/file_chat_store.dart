import "dart:convert";
import "dart:typed_data";

import "package:archive/archive.dart" show ZipEncoder;
import "package:file/file.dart";
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";

import "../model/bounded.dart";
import "../model/config.dart";
import "../model/read_only_dirs.dart";
import "../model/file_errors.dart";
import "../model/keyed_queue.dart";
import "../model/log.dart";
import "zip.dart" show archiveOf;
import "../model/chat_log.dart";
import "../model/chat_meta.dart";
import "../model/documents.dart";
import "../model/draft_files.dart";
import "../model/chat_store.dart";
import "../model/models.dart";
import "../model/plan.dart" show planFileName;
import "../model/artifact.dart";
import "../model/project.dart";

class FileChatStore implements ChatStore {
  FileChatStore(
    this.config, {
    this.deleteTree,
    ReadOnlyDirs? readOnlyDirs,
    this.revisions,
  }) : _write = RenameWriter(config.fs),
       _readOnly = readOnlyDirs ?? ReadOnlyDirs.none();

  final AppConfig config;

  /// Bumped after each artifact publish so an open viewer reloads.
  final ArtifactRevisions? revisions;

  FileSystem get _fs => config.fs;

  /// The platform's tree delete, which gets past the read-only directories
  /// (`ReadOnlyDirs`) and proot's mode-0000 stubs. Null in a test that makes
  /// neither.
  final Future<void> Function(String path)? deleteTree;

  /// A chat's `resources/` is one of these: the agent reads its attachments
  /// and never writes them.
  final ReadOnlyDirs _readOnly;

  /// Which project each chat is in, since a chat is addressed by its id alone.
  /// [list] fills it, and an id it has never seen is looked for on disk.
  final Map<String, String?> _projects = {};

  /// The moves under way, and how many there have been.
  Future<void> _moving = Future.value();
  int _moves = 0;

  /// What changes a chat's `state.json` or where it is, by chat. Only these
  /// wait for each other; a read waits for none of them.
  final _changes = KeyedQueue();

  /// For the documents beside the log, so a read never lands between a
  /// truncate and a write. The log itself is appended to.
  final RenameWriter _write;

  Future<String?> _readOrNull(String path) async {
    final file = _fs.file(path);
    return file.existsSync() ? file.readAsString() : null;
  }

  @override
  Future<List<ChatState>> list() async {
    while (true) {
      final moves = _moves;
      await _moving;
      final chats = await _listAll();
      // One moved meanwhile may have been missed in both its projects.
      if (moves == _moves) return chats;
    }
  }

  /// How many `state.json` reads a listing has open at once: one per chat
  /// would open a file per chat, past the descriptor limit of a large store.
  static const _readers = 16;

  Future<List<ChatState>> _listAll() async {
    final found = (await Future.wait([
      for (final project in everyProject(await config.projectNames()))
        _idsIn(project),
    ])).expand((ids) => ids).toList();
    final chats = <ChatState>[];
    await forEachBounded(found.length, _readers, (i) async {
      final (:id, :project) = found[i];
      final state = await _unlessGone(() => _readState(id, project));
      if (state != null) chats.add(state);
    });
    // By id where the dates tie, so the order does not depend on which read
    // landed first.
    return chats..sort(
      (a, b) => switch (b.updatedAt.compareTo(a.updatedAt)) {
        0 => a.id.compareTo(b.id),
        final order => order,
      },
    );
  }

  /// The chats a project's directory holds. Where a chat was found wins over
  /// what its `state.json` says, so one moved by hand is in the project it was
  /// moved to.
  Future<List<({String id, String? project})>> _idsIn(String? project) async {
    final dir = _fs.directory(config.chatsDir(project: project));
    return [
      for (final entity
          in await _unlessGone(() => dir.list().toList()) ?? const [])
        if (entity is Directory)
          (id: p.basename(entity.path), project: project),
    ];
  }

  /// A chat can be taken away before a listing reads it: by a move, which
  /// [list] looks again for, or by its deletion or its project's. A thunk,
  /// since memory's `list` throws before there is a future to catch.
  static Future<T?> _unlessGone<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } on FileSystemException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  Future<ChatState?> _readState(String id, String? project) async {
    final file = _fs.file(config.stateFile(id, project: project));
    if (!file.existsSync()) return null;
    // Before the read, which a move may overtake.
    _projects[id] = project;
    final text = await file.readAsString();
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      return ChatState.fromJson(json).copyWith(project: project);
    } catch (e) {
      logFailure("store", "state.json of $id could not be read", e);
      return null;
    }
  }

  @override
  Future<List<String>> listProjects() => config.projectNames();

  /// Where a chat's files already are, or null if it has none yet. Wrapped
  /// because being in the default project is `null` as well, and the two mean
  /// opposite things to a save.
  Future<({String? project})?> _locate(String chatId) async {
    if (_projects.containsKey(chatId)) return (project: _projects[chatId]);
    for (final project in [
      ...everyProject(await config.projectNames()),
      for (final offline in await config.offlineProjects()) offline.name,
    ]) {
      if (_fs.file(config.stateFile(chatId, project: project)).existsSync()) {
        _projects[chatId] = project;
        return (project: project);
      }
    }
    return null;
  }

  /// A chat nothing has been written for is answered as the default project.
  @override
  Future<String?> projectOf(String chatId) async =>
      (await _locate(chatId))?.project;

  @override
  Future<void> createProject(String name) =>
      config.ensureProjectDirs(project: name);

  @override
  Future<void> deleteProject(String name) async {
    // Each in its turn first, or a change under way would make its chat's
    // directories again. By where they are: a copy kept of another device's
    // chat can share its id with one here.
    await Future.wait([
      for (final (:id, :project) in await _idsIn(name))
        _changes.run(id, () => _delete(id, project)),
    ]);
    final path = config.projectDir(project: name);
    // The directory takes any path under it the document store still holds
    // as missing: one there again is not.
    config.documents.forgetTree(path);
    final dir = _fs.directory(path);
    if (dir.existsSync()) {
      final delete = deleteTree;
      delete != null ? await delete(path) : await dir.delete(recursive: true);
    }
    config.documents.forget(config.projectSettingsFile(project: name));
    _projects.removeWhere((_, project) => project == name);
  }

  @override
  Future<void> moveChat(String chatId, String? project) {
    _moves++;
    final move = _changes.run(chatId, () => _moveChat(chatId, project));
    // Its failure is the caller's.
    _moving = Future.wait([_moving, move.catchError((_) {})]);
    return move;
  }

  Future<void> _moveChat(String chatId, String? project) async {
    final was = await projectOf(chatId);
    final to = config.chatDir(chatId, project: project);
    final from = config.chatDir(chatId, project: was);
    if (!_fs.directory(from).existsSync() || from == to) return;
    await config.ensureProjectDirs(project: project);
    // The workspace is in the project's, not in the chat directory, so it is
    // a second move.
    final workspace = _fs.directory(config.workspaceDir(chatId, project: was));
    final target = config.workspaceDir(chatId, project: project);
    await _fs.directory(p.dirname(target)).create(recursive: true);
    // At one go: a chat looked for midway would be nowhere, and a copy kept
    // of one that is gone is dropped.
    _fs.directory(from).renameSync(to);
    _projects[chatId] = project;
    if (workspace.existsSync()) workspace.renameSync(target);
    // `state.json` names its project too, so a chat read straight off the
    // filesystem still knows where it is.
    final state = await _readState(chatId, project);
    if (state != null) await _writeState(state);
    // The move carried `meta.json` with the directory: what the document
    // store cached at either path is no longer what that path holds.
    _forgetMeta(chatId, was);
    _forgetMeta(chatId, project);
  }

  /// A chat's settings are read through `Documents`, cached by path, and its
  /// file moves or goes with its directory; both paths have to be read again.
  void _forgetMeta(String chatId, String? project) =>
      config.documents.forget(config.metaFile(chatId, project: project));

  @override
  Future<String> importChat(
    String dataDir,
    String chatId, {
    String? project,
  }) async {
    final from = AppConfig.forDirectory(_fs, dataDir);
    final state = ChatState.fromJson(
      jsonDecode(await _fs.file(from.stateFile(chatId)).readAsString())
          as Map<String, dynamic>,
    );
    final id = const Uuid().v4();
    await config.ensureProjectDirs(project: project);
    await _place(from.chatDir(chatId), config.chatDir(id, project: project));
    final workspace = from.workspaceDir(chatId);
    if (_fs.directory(workspace).existsSync()) {
      await _place(workspace, config.workspaceDir(id, project: project));
    }
    _projects[id] = project;
    _forgetMeta(id, project);
    // Only what a share packs: this one is someone else's, and may say more.
    await saveState(
      ChatState(
        id: id,
        title: state.title,
        createdAt: state.createdAt,
        updatedAt: DateTime.now(),
        project: project,
        imported: true,
      ),
    );
    await lockResources(id);
    return id;
  }

  /// [from] moved to [to], or copied where a rename cannot reach — another
  /// filesystem, as the system's temp directory often is.
  Future<void> _place(String from, String to) async {
    await _fs.directory(p.dirname(to)).create(recursive: true);
    try {
      await _fs.directory(from).rename(to);
    } on FileSystemException {
      await _fs.directory(to).create(recursive: true);
      await _copyDir(_fs.directory(from), to);
    }
  }

  @override
  Future<Chat> load(String id) async {
    final state = await _readState(id, await projectOf(id));
    if (state == null) throw StateError("no chat $id");
    return chatFrom(state, await readRecords(id));
  }

  @override
  Future<ChatState?> loadState(String id) async =>
      _readState(id, await projectOf(id));

  @override
  Future<List<ChatRecord>> readRecords(String chatId) async {
    final text = await _readOrNull(
      config.convFile(chatId, project: await projectOf(chatId)),
    );
    return text == null ? const [] : decodeLog(text);
  }

  @override
  Future<void> appendSubAgentRecords(
    String chatId,
    String agentId,
    List<ChatRecord> records,
  ) async {
    if (records.isEmpty) return;
    final project = await projectOf(chatId);
    // Unlike a chat's log, nothing has created this directory: a sub-agent's
    // first record is the first thing to name it.
    await config.fs
        .directory(config.subAgentsDir(chatId, project: project))
        .create(recursive: true);
    await config.fs
        .file(config.subAgentFile(chatId, agentId, project: project))
        .writeAsString(encodeLog(records), mode: FileMode.append);
  }

  @override
  Future<List<ChatRecord>> readSubAgentRecords(
    String chatId,
    String callId,
  ) async {
    final text = await _readOrNull(
      config.subAgentFile(chatId, callId, project: await projectOf(chatId)),
    );
    return text == null ? const [] : decodeLog(text);
  }

  @override
  Future<void> append(String chatId, List<ChatRecord> records) async {
    if (records.isEmpty) return;
    // No `ensureChatDirs`: every append follows the `saveState` that created
    // the chat's directory, and three directory checks per checkpoint are
    // three stats on the path a turn waits for.
    final project = await projectOf(chatId);
    // Straight onto the end of the file, not through [_write]: a rename would
    // have to write out everything already there to put one line on it.
    await _fs
        .file(config.convFile(chatId, project: project))
        .writeAsString(encodeLog(records), mode: FileMode.append);
  }

  @override
  Future<void> saveState(ChatState state) =>
      _changes.run(state.id, () => _writeState(state));

  @override
  Future<ChatState?> updateState(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  ) => _changes.run(chatId, () async {
    final changed = change(await loadState(chatId));
    return changed == null ? null : _writeState(changed);
  });

  /// Writes [state] and answers it as written, inside a turn of [_changes].
  Future<ChatState> _writeState(ChatState state) async {
    // Where the chat already is wins: a copy held from before it was moved
    // would otherwise write a second one back where it used to be. Its own
    // project only says where a chat that is nowhere yet should go.
    final located = await _locate(state.id);
    final project = located == null ? state.project : located.project;
    _projects[state.id] = project;
    await config.ensureChatDirs(state.id, project: project);
    final written = state.copyWith(project: project);
    await _write.write(
      config.stateFile(state.id, project: project),
      jsonEncode(written.toJson()),
    );
    return written;
  }

  @override
  Future<void> delete(String id) =>
      _changes.run(id, () async => _delete(id, await projectOf(id)));

  Future<void> _delete(String id, String? project) async {
    // The workspace first: it is what may refuse (a file a container left
    // owned by another user), and a chat whose own directory is gone is not
    // listed again, so its workspace would never be swept.
    for (final path in [
      config.workspaceDir(id, project: project),
      config.chatDir(id, project: project),
    ]) {
      final dir = _fs.directory(path);
      if (!dir.existsSync()) continue;
      // The tree delete gets past the locked `resources/` inside.
      final delete = deleteTree;
      delete != null ? await delete(path) : await dir.delete(recursive: true);
    }
    _forgetMeta(id, project);
    if (_projects[id] == project) _projects.remove(id);
  }

  @override
  Future<String> saveResource(
    String chatId,
    String filename,
    Uint8List bytes,
  ) async {
    final project = await projectOf(chatId);
    await config.ensureChatDirs(chatId, project: project);
    final resource = resourceName(filename);
    final dir = config.resourcesDir(chatId, project: project);
    await _readOnly
        .of(dir)
        .write(() => _fs.file(p.join(dir, resource)).writeAsBytes(bytes));
    return resource;
  }

  @override
  Future<void> lockResources(String chatId) async {
    final dir = config.resourcesDir(chatId, project: await projectOf(chatId));
    if (_fs.directory(dir).existsSync()) await _readOnly.of(dir).lock();
  }

  @override
  Future<Uint8List?> readResource(String chatId, String resource) async {
    final file = await _resourceFile(chatId, resource);
    return file.existsSync() ? file.readAsBytes() : null;
  }

  @override
  Future<void> deleteResource(String chatId, String resource) async {
    final file = await _resourceFile(chatId, resource);
    if (!file.existsSync()) return;
    await _readOnly.of(p.dirname(file.path)).write(file.delete);
  }

  Future<File> _resourceFile(String chatId, String resource) async {
    final dir = config.resourcesDir(chatId, project: await projectOf(chatId));
    return _fs.file(p.join(dir, p.basename(resource)));
  }

  @override
  Future<String?> saveDraftResource(
    String chatId,
    String filename,
    Uint8List bytes,
  ) => _changes.run(chatId, () async {
    final located = await _locate(chatId);
    if (located == null) return null;
    return DraftFiles(
      _fs,
      config.draftDir(chatId, project: located.project),
    ).save(filename, bytes);
  });

  @override
  Future<Uint8List?> readDraftResource(String chatId, String resource) =>
      _changes.run(chatId, () async {
        final project = await projectOf(chatId);
        return DraftFiles(
          _fs,
          config.draftDir(chatId, project: project),
        ).readResource(resource);
      });

  @override
  Future<void> deleteDraftResource(String chatId, String resource) =>
      _changes.run(chatId, () async {
        final project = await projectOf(chatId);
        await DraftFiles(
          _fs,
          config.draftDir(chatId, project: project),
        ).deleteResource(resource);
      });

  @override
  Future<ChatMeta> loadMeta(String chatId) async => ChatMeta.parse(
    await _readOrNull(
      config.metaFile(chatId, project: await projectOf(chatId)),
    ),
  );

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) async {
    final project = await projectOf(chatId);
    await config.ensureChatDirs(chatId, project: project);
    await _write.write(
      config.metaFile(chatId, project: project),
      meta.encode(),
    );
  }

  @override
  Future<CardStates> loadCardStates(String chatId) async {
    final text = await _readOrNull(
      config.cardStatesFile(chatId, project: await projectOf(chatId)),
    );
    if (text == null) return CardStates.none;
    final states = CardStates.tryParse(text);
    // A lost state is a card standing as it was shown.
    if (states == null) logFailure("cards", "$chatId's sm.json did not parse");
    return states ?? CardStates.none;
  }

  @override
  Future<void> saveCardStates(String chatId, CardStates states) async {
    final project = await projectOf(chatId);
    final file = config.cardStatesFile(chatId, project: project);
    // A chat deleted while its save waited has no folder to put one back in.
    if (!_fs.directory(p.dirname(file)).existsSync()) return;
    if (states.isEmpty) {
      if (_fs.file(file).existsSync()) await _fs.file(file).delete();
      return;
    }
    await _write.write(file, states.encode());
  }

  @override
  Future<Map<String, List<Object?>>> loadUnheard(String chatId) async {
    final text = await _readOrNull(
      config.unheardFile(chatId, project: await projectOf(chatId)),
    );
    if (text == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(text) as Map<String, dynamic>).entries)
          key: value as List<Object?>,
      };
    } on Object catch (e) {
      logFailure("inbox", "$chatId's inbox.json did not parse", e);
      return const {};
    }
  }

  @override
  Future<void> saveUnheard(
    String chatId,
    Map<String, List<Object?>> unheard,
  ) async {
    final file = config.unheardFile(chatId, project: await projectOf(chatId));
    // A chat deleted while its save waited has no folder to put one back in.
    if (!_fs.directory(p.dirname(file)).existsSync()) return;
    if (unheard.isEmpty) {
      if (_fs.file(file).existsSync()) await _fs.file(file).delete();
      return;
    }
    await _write.write(file, jsonEncode(unheard));
  }

  @override
  Future<String> createArtifact(
    String chatId,
    String sourceDir,
    String entryFile, {
    String? project,
  }) async {
    project = project ?? await projectOf(chatId);
    await config.ensureChatDirs(chatId, project: project);
    final artifactId = const Uuid().v4();
    await _publish(
      config.artifactDir(chatId, artifactId, project: project),
      sourceDir,
      entryFile,
      project: project,
      chatId: chatId,
      artifactId: artifactId,
    );
    return artifactId;
  }

  @override
  Future<void> updateArtifact(
    String chatId,
    String artifactId,
    String sourceDir,
    String entryFile, {
    String? project,
  }) async {
    final id = p.basename(artifactId);
    if (id != artifactId || id.isEmpty) return;
    project = project ?? await projectOf(chatId);
    final target = config.artifactDir(chatId, id, project: project);
    final dir = _fs.directory(target);
    if (dir.existsSync()) await dir.delete(recursive: true);
    await _publish(
      target,
      sourceDir,
      entryFile,
      project: project,
      chatId: chatId,
      artifactId: id,
    );
  }

  /// Copies [source] — a directory, or a file standing for its parent — into
  /// [target] and bumps [revisions]; see "Artifacts" in
  /// `packages/entoli_core/lib/agent/AGENTS.md`. A missing entry file is logged.
  Future<void> _publish(
    String target,
    String source,
    String entryFile, {
    required String? project,
    required String chatId,
    required String artifactId,
  }) async {
    if (_fs.file(source).existsSync()) source = p.dirname(source);
    await _fs.directory(target).create(recursive: true);
    await _copyDir(_fs.directory(source), target, links: false);
    final file = _fs.file(p.join(target, entryFile));
    if (!file.existsSync()) {
      logFailure(
        "artifact",
        "Entry file missing from published artifact: "
            "$target/$entryFile",
      );
      return;
    }
    revisions?.bump(
      ArtifactRevisions.key(
        project: project,
        chatId: chatId,
        artifactId: artifactId,
      ),
    );
  }

  @override
  Future<Uint8List?> readArtifactZip(
    String chatId,
    String artifactId, {
    String? project,
  }) async {
    // On the far side of this call is a peer-named id, so the id is held to
    // what `createArtifact` hands out — one path segment, the way
    // `readResource` basenames what it reads back.
    final id = p.basename(artifactId);
    if (id != artifactId || id.isEmpty) return null;
    project = project ?? await projectOf(chatId);
    final dir = config.artifactDir(chatId, id, project: project);
    if (!_fs.isDirectorySync(dir)) return null;
    // `base` is the artifact root itself: the entries come out named relative
    // to it, the shape the unzip on the far side writes back.
    return ZipEncoder().encodeBytes(await archiveOf(_fs, [dir], base: dir));
  }

  @override
  Future<String?> readPlan(String chatId) async {
    final project = await projectOf(chatId);
    final file = _fs.file(
      p.join(config.workspaceDir(chatId, project: project), planFileName),
    );
    return file.existsSync() ? file.readAsString() : null;
  }

  @override
  Future<String> artifactPath(
    String chatId,
    String artifactId, {
    String? project,
  }) async {
    project = project ?? await projectOf(chatId);
    return config.artifactDir(chatId, artifactId, project: project);
  }

  @override
  Future<Uint8List?> readSkillInstall(String chatId, String installId) async {
    final project = await projectOf(chatId);
    final dir = config.skillStagingDir(chatId, installId, project: project);
    final file = _fs.file(p.join(dir, "package.skill"));
    return file.existsSync() ? file.readAsBytes() : null;
  }
}

/// A link is never followed, which a link back up would make endless: it is
/// copied as the link, or with [links] false left out — for an artifact, where
/// what one points at is the workspace's.
Future<void> _copyDir(
  Directory source,
  String target, {
  bool links = true,
}) async {
  final fs = source.fileSystem;
  await for (final entity in source.list(followLinks: false)) {
    final dest = p.join(target, p.basename(entity.path));
    if (entity is Link) {
      if (links) await fs.link(dest).create(await entity.target());
    } else if (entity is File) {
      await fs.file(dest).writeAsBytes(await entity.readAsBytes());
    } else if (entity is Directory) {
      await fs.directory(dest).create(recursive: true);
      await _copyDir(entity, dest, links: links);
    }
  }
}
