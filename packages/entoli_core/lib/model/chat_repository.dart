import "dart:async";
import "server_prompts.dart";
import "dart:typed_data";

import "package:clock/clock.dart";
import "package:file/file.dart" show FileSystemException;
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";

import "config.dart";
import "confined_workspace.dart";
import "log.dart";
import "agent_backend.dart";
import "agent_definition.dart";
import "app_data.dart";
import "app_settings.dart";
import "builtin_project.dart";
import "chat_card_states.dart";
import "chat_log.dart";
import "chat_meta.dart";
import "chat_store.dart";
import "chat_title.dart";
import "documents.dart";
import "draft_files.dart";
import "goal.dart";
import "keyed_queue.dart";
import "models.dart";
import "plan.dart";
import "permission.dart";
import "project.dart";
import "wired_skill.dart";
import "project_folder.dart";
import "project_settings.dart";
import "settings/address.dart";
import "settings/origin.dart";
import "settings/setting.dart";
import "settings/settings_repo.dart";
import "sync/data_merge.dart";
import "sandbox_grant.dart";
import "prompt_library.dart";
import "reply_suggestions.dart";
import "shell.dart";
import "offline_project.dart";
import "sync/chat_merge.dart";
import "background_report.dart" show ChatInbox, KeptReport;
import "shell_job.dart" show ChatShellJobs;
import "sub_agents.dart" show ForkSource, forkOf, forkRecords;
import "temp_chat_ttl.dart";
import "tristate.dart";

/// What changed on disk, as [ChatRepository.changes] reports it; the sync
/// layer's whole view of this device.
sealed class RepoEvent {
  const RepoEvent();
}

/// The chats this device mirrors from a paired one: reads answer from the
/// mirror and writes complete once the home device answers them.
abstract interface class RemoteChats {
  /// The mirror's head, or null where [chatId] is not a mirror.
  ChatState? stateOf(String chatId);
  Chat? chatOf(String chatId);

  /// The device [chatId] runs on while this device mirrors it; null for this
  /// device's own chats, and for a copy kept here while its home is away.
  String? homeOf(String chatId);
  Future<ChatState> saveState(ChatState state, {required bool reanchor});
  Future<void> saveMeta(String chatId, ChatMeta meta);
  Future<void> retitle(String chatId, String title);
  Future<void> delete(String chatId);
}

/// A write to a mirrored chat the home device did not take: it no longer has
/// that chat, refused the change, or never answered. The reason is what a
/// notice shows; the call ends without the write.
class RemoteWriteFailed implements Exception {
  const RemoteWriteFailed(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

class Appended extends RepoEvent {
  const Appended(this.chatId, this.records);

  final String chatId;
  final List<ChatRecord> records;
}

class StateChanged extends RepoEvent {
  const StateChanged(this.state);

  final ChatState state;
}

class MetaChanged extends RepoEvent {
  const MetaChanged(this.chatId);

  final String chatId;
}

/// A chat's dynamic cards moved: the whole `sm.json`.
class CardStatesChanged extends RepoEvent {
  const CardStatesChanged(this.chatId, this.states);

  final String chatId;
  final CardStates states;
}

class Deleted extends RepoEvent {
  const Deleted(this.chatId);

  final String chatId;
}

class Moved extends RepoEvent {
  const Moved(this.chatId, this.project);

  final String chatId;
  final String? project;
}

/// A project made or deleted; chats a deletion took are in the list this sends a
/// mirror again, not a [Deleted] each.
class ProjectsChanged extends RepoEvent {
  const ProjectsChanged({this.deleted = const []});

  final List<String> deleted;
}

class ProjectSettingsChanged extends RepoEvent {
  const ProjectSettingsChanged(this.project);

  final String? project;
}

/// The UI's door to storage and the agent; resolves which model a chat runs on
/// and owns which thread is being read.
class ChatRepository {
  ChatRepository(
    this._store,
    this._backend,
    this._data, {
    PromptLibrary Function(String? project)? libraryFor,
    ProjectFolders Function(String? project)? projectFolders,
    this.serverPrompts = const NoServerPrompts(),
    this._modelHere = _everywhere,
  }) : _libraryFor = libraryFor ?? ((_) => PromptLibrary.empty),
       _foldersOf = projectFolders ?? ((_) => const ProjectFolders.none());

  final ChatStore _store;

  /// The shell's, per project: [Shell.projectFolders].
  final ProjectFolders Function(String? project) _foldersOf;
  final AgentBackend _backend;

  /// Whether a chat's own pick names a model that is here; see [chatModelOf].
  final bool Function(ModelChoice pick) _modelHere;

  final AppData _data;

  AppConfig get _config => _data.config;

  /// Resolves the library a message's references are composed against. See
  /// [composeUserPrompt].
  final PromptLibrary Function(String? project) _libraryFor;

  /// Where a `/server:prompt` is fetched before its message is composed.
  final ServerPrompts serverPrompts;

  late final _write = RenameWriter(_config.fs);

  late final _repo = SettingsRepo(_data);

  /// Draft saves for one chat take turns, so one's cleanup cannot remove the
  /// files another just wrote.
  final _drafts = KeyedQueue();

  /// A mirrored chat's draft, kept in memory while the app runs since a mirror
  /// has no state of its own on disk.
  final _mirrorDrafts = <String, Draft>{};

  /// Chats whose directory is going: a settings write that lands after the
  /// removal puts the file back into a directory that is being deleted.
  /// Counted, since a chat's own delete and its project's can overlap.
  final _deleting = <String, int>{};

  /// Runs [delete] with [ids] counted as going from before its first await, so
  /// a save queued from then on sees them going rather than writes them back.
  Future<void> _whileDeleting(
    Iterable<String> ids,
    Future<void> Function() delete,
  ) async {
    for (final id in ids) {
      _deleting.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
    try {
      await delete();
    } finally {
      // A write queued while the directory went runs out its turn first.
      await _data.settle();
      for (final id in ids) {
        if (_deleting.update(id, (n) => n - 1) == 0) _deleting.remove(id);
      }
    }
  }

  /// A chat's or a project's settings writes take turns with its move and
  /// its delete ([inDocumentTurn]), keyed `(chat: id)` or `(project: name)`:
  /// a write checked against a directory that then went would make it again.
  final _documentTurns = KeyedQueue();

  /// The skills and agents a turn in [project] can name.
  PromptLibrary libraryOf(String? project) => _libraryFor(project);

  final _changes = StreamController<RepoEvent>.broadcast();

  RemoteChats? remote;

  /// Whether [chatId] is a paired device's, and runs there.
  bool isMirrored(String chatId) => remote?.stateOf(chatId) != null;

  /// The device [chatId] runs on: a mirror's home, this device for its own
  /// chats and for a copy kept here while its home is away.
  SettingsOrigin originOf(String chatId) =>
      SettingsOrigin.of(remote?.homeOf(chatId));

  ProjectSettings _projectAt(SettingsOrigin origin, String? project) =>
      _repo.projectAt(origin, project: project);

  Stream<RepoEvent> get changes => _changes.stream;

  Future<List<ChatState>> listChats() => _store.list();

  /// Which of [chats]' projects run Omada, for a paired device to style them.
  List<String> omadaProjects(Iterable<ChatState> chats) => [
    for (final project in {for (final c in chats) c.project})
      if (project != null &&
          omadaFor(project, projectOmada: _repo.project(project).omada))
        project,
  ];

  /// Make a chat and write it; a chat with nothing in its `meta.json` follows the
  /// app default wherever it moves. See "Starting a chat, and naming it".
  Future<Chat> createChat({
    String? title,
    String? project,
    ChatMeta? meta,
    String? parent,
  }) async {
    final base = await _backend.createChat(title: title);
    final chat = base.copyWith(
      state: base.state.copyWith(project: project, parent: parent),
    );
    // Only where there is a meta to place: the store learns where a chat lives
    // from its first `saveState`, and a meta written before that goes under the
    // default project whatever [project] says.
    if (meta != null && !meta.isEmpty) {
      await _store.saveState(chat.state);
      await saveMeta(chat.state.id, meta);
    }
    return chat.copyWith(state: await saveState(chat.state));
  }

  /// Copy [from]'s conversation into [into], an empty chat, leaving out the turn
  /// under way and saving its files under [into]'s `resources/`.
  Future<void> forkInto(String from, String into, ForkSource fork) async {
    Future<String> copy(String resource, String filename) =>
        _copyResource(from, into, resource, filename);
    Future<MessagePart> copied(MessagePart part) async => switch (part) {
      FilePart() => part.copyWith(
        resource: await copy(part.resource, part.filename),
      ),
      ToolCallPart(
        toolCall: ToolCall(card: ToolCard(:final images?) && final card),
      ) =>
        part.copyWith.toolCall(
          card: card.copyWith(
            images: {
              for (final MapEntry(:key, :value) in images.entries)
                key: await copy(value, p.basename(key)),
            },
          ),
        ),
      _ => part,
    };
    final messages = await Future.wait([
      for (final message in forkOf(fork.conversation))
        Future.wait(
          message.parts.map(copied),
        ).then((parts) => message.copyWith(parts: parts)),
    ]);
    await append(into, forkRecords(messages, fork.compactions));
  }

  /// [resource] saved under [into], or its old name where it is gone:
  /// the projection names a file it cannot load.
  Future<String> _copyResource(
    String from,
    String into,
    String resource,
    String filename,
  ) async {
    final bytes = await _store.readResource(from, resource);
    return bytes == null
        ? resource
        : _store.saveResource(into, filename, bytes);
  }

  Future<List<String>> listProjects() => _store.listProjects();

  /// Whether [project] — null the default — is one there is: the default and the
  /// built-ins always are, a user's while its directory is.
  Future<bool> isProject(String? project) async =>
      project == null ||
      isBuiltinProject(project) ||
      (await listProjects()).contains(project);

  /// A name the user may create: [isProjectName] is the gate.
  Future<void> createProject(String name) async {
    if (!isProjectName(name)) {
      throw ArgumentError.value(name, "name", "not a project name");
    }
    await _store.createProject(name);
    _changes.add(const ProjectsChanged());
  }

  /// The chats go with it, so their sessions are dropped the way deleting one
  /// at a time would drop them. Only a user's project can be deleted; the app's
  /// own cannot be.
  Future<void> deleteProject(String name) async {
    if (!isProjectName(name)) {
      throw ArgumentError.value(name, "name", "not a project name");
    }
    final deleted = [
      for (final chat in await listChats())
        if (chat.project == name) chat.id,
    ];
    await _whileDeleting(deleted, () async {
      for (final id in deleted) {
        await _backend.disposeChat(id);
        // A chat's settings write already in its turn lands first.
        await _documentTurns.run((chat: id), () async {});
      }
      await _foldersOf(
        name,
      ).reap(under: _config.projectWorkspaceDir(project: name));
      await _documentTurns.run((project: name), () async {
        await _data.remove(
          SettingAddress.project(SettingsOrigin.here, project: name),
        );
        await _store.deleteProject(name);
      });
      _changes.add(ProjectsChanged(deleted: deleted));
    });
  }

  /// File a chat under another project, ending a turn still running first: it
  /// holds the directories about to move.
  Future<void> moveChat(String chatId, String? project) async {
    final from = await _store.projectOf(chatId);
    if (from != project) {
      await abortChat(chatId);
      _backend.closeChatShell(chatId, project: from);
    }
    await _documentTurns.run((
      chat: chatId,
    ), () => _store.moveChat(chatId, project));
    if (from != project) {
      await _foldersOf(
        project,
      ).repair(under: _config.workspaceDir(chatId, project: project));
    }
    _changes.add(Moved(chatId, project));
  }

  /// The chats a report kept from the last launch would wake; nothing else opens
  /// them.
  Future<List<String>> chatsOwedAWake() async {
    final owed = <String>[];
    for (final chat in await listChats()) {
      if (isMirrored(chat.id)) continue;
      final kept = await _store
          .loadUnheard(chat.id)
          .catchError((Object _) => const <String, List<Object?>>{});
      final own = (kept[chat.id] ?? const []).map(KeptReport.fromJson);
      if (own.any((report) => report?.notification != null)) owed.add(chat.id);
    }
    return owed;
  }

  /// [conversation] as a room holds it: the chat, or a sub-agent's transcript
  /// under the chat's state.
  Future<Chat> openConversation(ConversationRef conversation) async {
    // A mirror's agent runs on its home, which keeps what it has unheard.
    if (!isMirrored(conversation.chatId)) {
      await _backend.restoreInboxes(conversation.chatId);
    }
    final agentId = conversation.agentId;
    if (agentId == null) return openChat(conversation.chatId);
    final state = await loadState(conversation.chatId);
    if (state == null) throw StateError("no chat ${conversation.chatId}");
    return chatFrom(state, await subAgentRecords(conversation.chatId, agentId));
  }

  /// Add to [conversation]'s log: the chat's, or a sub-agent's transcript held by
  /// the backend's feed while it runs.
  Future<void> appendTo(
    ConversationRef conversation,
    List<ChatRecord> records,
  ) async {
    final agentId = conversation.agentId;
    if (agentId == null) return append(conversation.chatId, records);
    final (chatId, feed) = (conversation.chatId, _backend.subAgents);
    if (!feed.holds(chatId, agentId)) {
      feed.open(chatId, agentId, await subAgentRecords(chatId, agentId));
    }
    await _store.appendSubAgentRecords(chatId, agentId, records);
    feed.add(chatId, agentId, records);
  }

  Future<Chat> openChat(String id) async {
    if (remote?.chatOf(id) case final mirrored?) return mirrored;
    final chat = await _store.load(id);
    return chat.copyWith(cardStates: await cards.of(id));
  }

  /// This device's chats' `sm.json`; a mirror's arrive with its chat.
  late final cards = ChatCardStates(
    _store,
    (chatId, states) => _changes.add(CardStatesChanged(chatId, states)),
  );

  /// Write `state.json` and the directories under it, maintaining the chat's TTL
  /// anchor; the conversation is written separately through [append].
  ///
  /// The TTL is resolved afresh on every save, so a widened window extends a
  /// chat from its original anchor; [reanchor] resets `tempTtlSince` to now for
  /// a setting change, where a turn leaves it false.
  Future<ChatState> saveState(ChatState state, {bool reanchor = false}) async {
    if (isMirrored(state.id)) {
      return remote!.saveState(state, reanchor: reanchor);
    }
    // Where the chat already is wins, as in the store: a copy is listed under
    // its project's name at home.
    final project = await _store.projectOf(state.id) ?? state.project;
    final ttl = await _resolveTempTtl(state.id, project: project);
    final dur = tempChatTtlDuration(ttl);
    DateTime? since = state.tempTtlSince;
    DateTime? expiresAt = state.tempTtlExpiresAt;
    if (dur == null) {
      since = null;
      expiresAt = null;
    } else {
      since = reanchor ? DateTime.now() : (since ?? DateTime.now());
      expiresAt = since.add(dur);
    }
    final anchored = state.copyWith(
      project: project,
      tempTtlSince: since,
      tempTtlExpiresAt: expiresAt,
    );
    // A stored chat's title is [retitle]'s to change, and its pull requests
    // [setPullRequests]': callers hold a copy from before the last of either.
    // Its draft is [setDraft]'s for the same reason.
    final written = await _update(
      state.id,
      (saved) => anchored.copyWith(
        title: saved?.title ?? state.title,
        pullRequests: saved?.pullRequests ?? state.pullRequests,
        draft: saved == null ? state.draft : saved.draft,
        draftFiles: saved == null ? state.draftFiles : saved.draftFiles,
      ),
    );
    return written!;
  }

  /// The one way a chat's pull requests are written; onto what is on disk, since
  /// the chat may have been renamed or deleted meanwhile.
  Future<void> setPullRequests(String chatId, List<PullRequest> found) =>
      _update(chatId, (saved) => saved?.copyWith(pullRequests: found));

  /// What the composer held when [chatId] was left; an empty draft clears the
  /// saved one and the files it held. A mirrored chat has no state of its own,
  /// so its draft is kept in memory rather than written.
  Future<void> setDraft(String chatId, Draft draft) => _drafts.run(
    chatId,
    () async {
      if (isMirrored(chatId)) {
        if (draftIsEmpty(draft)) {
          _mirrorDrafts.remove(chatId);
        } else {
          _mirrorDrafts[chatId] = draft;
        }
        return;
      }
      final files = <DraftFile>[];
      final (:text, :attachments) = draft;
      final empty = draftIsEmpty(draft);
      try {
        for (final a in attachments) {
          final resource = await _store.saveDraftResource(
            chatId,
            a.filename,
            a.bytes,
          );
          if (resource == null) {
            await _dropDraftFiles(chatId, files);
            return;
          }
          files.add(draftFileOf(a, resource));
        }
        final old = <DraftFile>[];
        // A draft is this device's alone: nothing else in the app reads it from
        // a state change, and broadcasting one would rescan the sidebar and
        // mark an offline copy as edited.
        final written = await _store.updateState(chatId, (saved) {
          if (saved == null) return null;
          final had =
              (saved.draft ?? "").isNotEmpty || saved.draftFiles.isNotEmpty;
          if (empty && !had) return null;
          old.addAll(saved.draftFiles);
          return saved.copyWith(draft: empty ? null : text, draftFiles: files);
        });
        if (written == null) {
          await _dropDraftFiles(chatId, files);
          return;
        }
        final keep = {for (final f in files) f.resource};
        await _dropDraftFiles(chatId, draftFilesReplaced(old, keep));
      } catch (_) {
        await _dropDraftFiles(chatId, files);
        rethrow;
      }
    },
  );

  Future<void> _dropDraftFiles(String chatId, List<DraftFile> files) =>
      dropDraftFiles(
        files,
        (f) => _store.deleteDraftResource(chatId, f.resource),
        "could not remove a draft file of $chatId",
      );

  /// What [setDraft] saved with [chatId] left in its composer; null when it
  /// held nothing or the chat is gone.
  Future<Draft?> loadDraft(String chatId) => _drafts.run(chatId, () async {
    if (isMirrored(chatId)) return _mirrorDrafts[chatId];
    final state = await loadState(chatId);
    if (state == null) return null;
    final text = state.draft ?? "";
    if (text.isEmpty && state.draftFiles.isEmpty) return null;
    final attachments = <Attachment>[];
    for (final f in state.draftFiles) {
      try {
        final bytes = await _store.readDraftResource(chatId, f.resource);
        if (bytes == null) continue;
        attachments.add(
          Attachment(filename: f.filename, mimeType: f.mimeType, bytes: bytes),
        );
      } catch (e) {
        logFailure("draft", "could not read a draft file of $chatId", e);
      }
    }
    final loaded = (text: text, attachments: attachments);
    return draftIsEmpty(loaded) ? null : loaded;
  });

  /// Wait for the draft writes queued so far, so a teardown can let them land.
  Future<void> flushDrafts() => _drafts.done;

  /// [ChatStore.updateState], and the word of it; the whole state, which is what
  /// a mirror is sent.
  Future<ChatState?> _update(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  ) async {
    final written = await _store.updateState(chatId, change);
    if (written != null) _changes.add(StateChanged(written));
    return written;
  }

  /// Re-anchor one chat to now; null where it has no state.
  Future<ChatState?> reanchorTtl(String chatId) async {
    final state = remote?.stateOf(chatId) ?? await loadState(chatId);
    return state == null ? null : saveState(state, reanchor: true);
  }

  /// Re-anchor every chat in a project to now; null is the default project.
  Future<void> reanchorProjectTtl(String? project) async {
    final chats = await listChats();
    await Future.wait([
      for (final c in chats.where((c) => c.project == project))
        saveState(c, reanchor: true),
    ]);
  }

  /// Re-anchor every chat, in every project, to now.
  Future<void> reanchorAllTtl() async {
    final chats = await listChats();
    await Future.wait(chats.map((c) => saveState(c, reanchor: true)));
  }

  /// Add to a chat's log; the only way a conversation is written.
  Future<void> append(String chatId, List<ChatRecord> records) async {
    await _store.append(chatId, records);
    _changes.add(Appended(chatId, records));
  }

  /// Whether [chatId] is here as a copy of another device's chat.
  Future<bool> isCopy(String chatId) async =>
      isOfflineProject(await _store.projectOf(chatId));

  /// [project]'s instructions, empty where it has none; null where they
  /// cannot be read.
  Future<String?> projectInstructions(String? project) async {
    final file = _config.fs.file(
      _config.projectInstructionsFile(project: project),
    );
    try {
      return file.existsSync() ? await file.readAsString() : "";
    } on FileSystemException catch (e) {
      logFailure("projects", "instructions could not be read", e);
      return null;
    }
  }

  Future<void> saveProjectInstructions(String? project, String text) async {
    if (await projectInstructions(project) == text) return;
    final path = _config.projectInstructionsFile(project: project);
    final file = _config.fs.file(path);
    if (text.isEmpty) {
      await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await _write.write(path, text);
  }

  /// Whether [chatId] is a chat of this device's own, rather than a copy of
  /// another's.
  Future<bool> isOwn(String chatId) async =>
      !await isCopy(chatId) && await _store.loadState(chatId) != null;

  /// Join [theirs], another device's log of the chat, into this one's.
  Future<void> merge(String chatId, List<ChatRecord> theirs) async {
    final merge = ChatMerge(ours: await readRecords(chatId), theirs: theirs);
    if (merge.records.isEmpty) return;
    await append(chatId, merge.records);
    await _backend.resetSession(ConversationRef.chat(chatId));
  }

  /// A copy's files were written anew: nothing read of them before is held.
  Future<void> rewritten(String chatId) async {
    cards.forget(chatId);
    await _backend.resetSession(ConversationRef.chat(chatId));
  }

  /// A title change on its own, the title and nothing else; the conversation is
  /// deliberately not written since a turn may still be adding to it.
  Future<void> retitle(String chatId, String title) async {
    if (isMirrored(chatId)) return remote!.retitle(chatId, title);
    // Onto what is on disk: the caller's copy is older than the turn writing
    // beside it.
    await _update(chatId, (saved) => saved?.copyWith(title: title));
  }

  /// A name for a new chat from the first thing said in it; null when no title
  /// provider is configured, for a `!` message, and for a callback but `/goal`.
  Future<String?> suggestTitle(String text) async {
    final settings = _repo.app;
    final provider = settings.titleProviderId;
    final model = settings.titleModelId;
    if (provider == null || text.trim().isEmpty) return null;
    if (shellBypassCommand(text) != null) return null;
    // A goal names its chat by the objective: it is the one callback that is
    // a thing said, and the slash and the name are not part of what.
    var said = text;
    if (wiredSkillFromText(text) case final wired?) {
      if (wired.skill != WiredSkill.goal) return null;
      if (GoalCommand.parse(wired.arguments) case GoalSet(:final objective)) {
        said = objective;
      } else {
        return null;
      }
    }
    final answer = await _backend.ask(
      titlePrompt(said),
      model: model,
      provider: provider,
    );
    return answer == null ? null : cleanTitle(answer);
  }

  /// What suggests replies under an answer, as the settings stand; null
  /// where that is off.
  ReplySuggester? get replySuggester =>
      ReplySuggester.from(_repo.app, _backend);

  Future<ChatMeta> loadMeta(String chatId) async => _repo
      .chatAt(originOf(chatId), project: await projectOf(chatId), chat: chatId)
      .copy();

  Future<void> saveMeta(String chatId, ChatMeta meta) async {
    if (!originOf(chatId).isHere) {
      await remote!.saveMeta(chatId, meta);
      _changes.add(MetaChanged(chatId));
      return;
    }
    final saved = await _atChat(chatId, (at) async {
      await _writeAll(meta.doc, at, "a change to $chatId's settings");
      return true;
    });
    if (saved != null) _changes.add(MetaChanged(chatId));
  }

  /// [write] on [chatId]'s settings document here, where the chat is now, in
  /// the chat's turn. Null where the chat is going or gone: it has nowhere to
  /// keep its settings.
  Future<T?> _atChat<T>(
    String chatId,
    Future<T> Function(SettingAddress at) write,
  ) => _documentTurns.run((chat: chatId), () async {
    if (_deleting.containsKey(chatId)) return null;
    if (await _store.loadState(chatId) == null) return null;
    final at = await _chatHere(chatId);
    // A delete begun during the lookups waits on this turn; it wins.
    if (_deleting.containsKey(chatId)) return null;
    return write(at);
  });

  /// [write] on [project]'s settings document here, in the project's turn.
  /// Null where it is not a project here, or was deleted on the way. An
  /// offline copy's project counts while its directory does.
  Future<T?> _atProject<T>(String? project, Future<T> Function() write) =>
      _documentTurns.run((project: project), () async {
        final here = isOfflineProject(project)
            ? _config.fs
                  .directory(_config.projectDir(project: project))
                  .existsSync()
            : await isProject(project);
        return here ? write() : null;
      });

  /// [write] on the document [at] names here, in its chat's or its project's
  /// turn, so a move or a delete cannot cross it: what a paired device's
  /// write lands through. False where that chat or project is not here, or is
  /// no longer at [at]; an offline copy's project is never a peer's to write.
  Future<bool> inDocumentTurn(
    SettingAddress at,
    Future<void> Function() write,
  ) async {
    Future<bool> run() async {
      await write();
      return true;
    }

    return switch (at.scope) {
      SettingScope.app => throw ArgumentError.value(at, "at", "not a turn's"),
      SettingScope.project when isOfflineProject(at.project) => false,
      SettingScope.project => await _atProject(at.project, run) ?? false,
      SettingScope.chat =>
        await _atChat(at.chat!, (here) async => here == at && await run()) ??
            false,
    };
  }

  /// Writes [doc] at [at] here, logging a refusal as [about].
  Future<void> _writeAll(
    SettingsDocument doc,
    SettingAddress at,
    String about,
  ) async {
    if (await _repo.writeAll(doc, at) case final refused?) {
      logFailure("chat", "$about did not land: $refused");
    }
  }

  /// Reports a chat's settings written here by a paired device, the way
  /// [saveMeta] does, so everything following [changes] sees it.
  void reportMeta(String chatId) => _changes.add(MetaChanged(chatId));

  /// Reports a project's settings written here by a paired device, the way
  /// [saveProjectSettings] does, so everything following [changes] sees it.
  void reportProjectSettings(String? project) =>
      _changes.add(ProjectSettingsChanged(project));

  /// [chatId]'s settings as they cross to another device: this device's
  /// document at the chat's origin, key by key with the stamp each last
  /// changed at, less what does not sync. What a copy is told and tells.
  Future<WireFields> metaFields(String chatId) async =>
      everyDeviceFields(_data.document(await _chatHere(chatId)), app: _appDoc);

  /// [chatId]'s settings document here, under the project it is in now.
  Future<SettingAddress> _chatHere(String chatId) async => SettingAddress.chat(
    SettingsOrigin.here,
    chatId,
    project: await _store.projectOf(chatId),
  );

  /// Merges [fields] — another device's answer for one of this device's
  /// chats — into the chat's settings document here: the `everyDevice` keys
  /// only, the later change's, with this device's winning a tie unless
  /// [localWins] is false. Whether anything changed.
  Future<bool> mergeMeta(
    String chatId,
    WireFields fields, {
    required bool localWins,
  }) async {
    // Where the chat's files are, not where it runs: a kept copy's settings
    // document is at the copy, even while its home device is online.
    final changed = await _atChat(
      chatId,
      (at) => _mergeStored(at, fields, localWins: localWins),
    );
    return changed ?? false;
  }

  /// [project]'s settings as they cross, like [metaFields]; [draft]'s where
  /// they were read from a document other than the one kept here.
  WireFields projectFields(String? project, {ProjectSettings? draft}) =>
      everyDeviceFields((draft ?? _repo.project(project)).doc, app: _appDoc);

  /// Merges [fields] into [project]'s settings here, as [mergeMeta] does.
  /// Whether anything changed; the caller reports it.
  Future<bool> mergeProjectSettings(
    String? project,
    WireFields fields, {
    required bool localWins,
  }) async =>
      await _atProject(
        project,
        () => _mergeStored(
          SettingAddress.project(SettingsOrigin.here, project: project),
          fields,
          localWins: localWins,
        ),
      ) ??
      false;

  /// Merges [fields] into this device's document at [at]: the `everyDevice`
  /// keys only, and persisted where any moved. Whether anything changed.
  Future<bool> _mergeStored(
    SettingAddress at,
    WireFields fields, {
    required bool localWins,
  }) async {
    var changed = false;
    // In the document's turn, so it cannot land after the document went.
    await _data.update(
      at,
      change: (doc) {
        changed = mergeEveryDevice(
          doc,
          fields,
          scope: at.scope,
          app: _appDoc,
          localWins: localWins,
        );
      },
    );
    return changed;
  }

  /// Make what this device holds of a paired device's chat what it was told,
  /// without reporting it as a change. The copy's draft is this device's, so
  /// the home's never replaces it. [meta] are the home device's settings
  /// fields: the later change's win, the home's where neither changed.
  Future<void> saveCopy(ChatState state, WireFields meta) async {
    final saved = await _store.loadState(state.id);
    await _store.saveState(
      state.copyWith(
        draft: saved?.draft,
        draftFiles: saved?.draftFiles ?? const [],
      ),
    );
    await mergeMeta(state.id, meta, localWins: false);
  }

  /// The app's settings document, which the gates on publishing read.
  SettingsDocument get _appDoc =>
      _data.document(SettingAddress.app(SettingsOrigin.here));

  Future<void> deleteCopies(String deviceId) async {
    for (final project in await _config.offlineProjects()) {
      if (project.deviceId == deviceId) {
        await _store.deleteProject(project.name);
      }
    }
    final rest = _config.fs.directory(_config.offlineDeviceDir(deviceId));
    if (rest.existsSync()) await rest.delete(recursive: true);
  }

  ProjectSettings projectSettings(String? project) =>
      _repo.project(project).copy();

  Future<void> saveProjectSettings(
    String? project,
    ProjectSettings settings,
  ) async {
    final saved = await _atProject(project, () async {
      await _writeAll(
        settings.doc,
        SettingAddress.project(SettingsOrigin.here, project: project),
        "${project ?? "the default project"}'s settings",
      );
      return true;
    });
    if (saved == null) throw RemoteWriteFailed(_notHere(project));
    _changes.add(ProjectSettingsChanged(project));
  }

  /// Sets [values] in [project]'s settings here in the project's turn, so a
  /// delete cannot cross it and bring the project back. Answers a refusal,
  /// null where they landed.
  Future<String?> putProjectSettings(
    String? project,
    Map<Setting, Object?> values,
  ) async {
    final at = SettingAddress.project(SettingsOrigin.here, project: project);
    final put = await _atProject(project, () async {
      return (refused: await _repo.putAll(values, at));
    });
    if (put == null) return _notHere(project);
    if (put.refused == null) _changes.add(ProjectSettingsChanged(project));
    return put.refused;
  }

  static String _notHere(String? project) =>
      "${project ?? "the default project"} is no longer a project here";

  Future<ChatState?> loadState(String chatId) => _store.loadState(chatId);

  /// Reports a chat written straight to the store, as an imported share is,
  /// the way a save would, so everything following [changes] sees it.
  Future<void> reportStored(String chatId) async {
    final state = await loadState(chatId);
    if (state != null) _changes.add(StateChanged(state));
  }

  /// The chat's raw log, in order; the sync layer streams these to a mirror
  /// following from where it already is.
  Future<List<ChatRecord>> readRecords(String chatId) =>
      _store.readRecords(chatId);

  ChatShellJobs jobsOf(String chatId) => _backend.jobsOf(chatId);

  ChatInbox inboxOf(ConversationRef conversation) =>
      _backend.inboxOf(conversation);

  Stream<SubAgentAppend> get subAgentAppends => _backend.subAgents.appends;

  /// Sub-agent [agentId]'s transcript: what memory holds while it runs, the file
  /// once it is over.
  Future<List<ChatRecord>> subAgentRecords(
    String chatId,
    String agentId,
  ) async =>
      _backend.subAgents.held(chatId, agentId) ??
      await _store.readSubAgentRecords(chatId, agentId);

  /// [history] is what was said before this prompt, passed in because the turn's
  /// own records are still on their way to the store; [replaces] says the turn
  /// stands in for one already in the conversation.
  Stream<AgentEvent> sendPrompt(
    ConversationRef conversation,
    Message prompt, {
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    bool replaces = false,
    required String participant,
    bool mayDecline = false,
    SteerInbox? steers,
    GoalReader? goal,
    PlanReader? plan,
  }) async* {
    if (replaces && conversation.isChat) {
      await _backend.resetSession(conversation);
    }
    yield* _backend.sendPrompt(
      conversation,
      prompt,
      history: history,
      compactions: compactions,
      participant: participant,
      mayDecline: mayDecline,
      settings: await _turnSettings(
        conversation.chatId,
        participant: participant,
        goal: goal,
        plan: plan,
      ),
      steers: steers,
    );
  }

  /// Carry on the turn [history] ends in; it runs under the chat's settings as
  /// they are now, not as they were when the turn was cut off.
  Stream<AgentEvent> resumeTurn(
    ConversationRef conversation, {
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    required String participant,
    SteerInbox? steers,
    GoalReader? goal,
    PlanReader? plan,
  }) async* {
    yield* _backend.resumeTurn(
      conversation,
      history: history,
      compactions: compactions,
      participant: participant,
      settings: await _turnSettings(
        conversation.chatId,
        participant: participant,
        goal: goal,
        plan: plan,
      ),
      steers: steers,
    );
  }

  /// The context chat [chatId]'s model reads, held to Total Context: the
  /// window of [participant]'s preferred LLM where it names one, else the
  /// chat's model's.
  ///
  /// On a paired device's chat this is what its home published with the chat's
  /// settings, held to that device's Total Context: the model's window is a
  /// fact about the catalog where the chat runs, which this device may not
  /// have. Where the home has published none, the catalog here answers, as it
  /// did before a window was published at all.
  Future<int> contextWindowOf(String chatId, {String? participant}) async {
    final origin = originOf(chatId);
    final settings = _repo.appAt(origin);
    final meta = await loadMeta(chatId);
    if (!origin.isHere) {
      if (_publishedWindow(meta, participant) case final window?) {
        return settings.contextWindow(window);
      }
    }
    final project = participant == null ? null : await projectOf(chatId);
    return settings.contextWindow(
      _windowOf(meta, settings, project: project, participant: participant),
    );
  }

  /// The model window [participant]'s preferred LLM has where the catalog here
  /// knows it, for [meta]'s chat in [project].
  int? _windowOf(
    ChatMeta meta,
    AppSettings settings, {
    required String? project,
    required String? participant,
  }) => _backend.contextWindowOf(
    _modelFor(
      meta: meta,
      settings: settings,
      project: project,
      participant: participant,
    ),
  );

  /// Puts the model windows [chatId]'s turns are measured against into its
  /// settings document here, for a device mirroring it to read: the chat's
  /// own model under [_ownWindow], and each of the project's agents that may
  /// pick a model of its own under its name. A chat this device does not run
  /// has none to publish.
  Future<void> publishContextWindows(String chatId) async {
    if (!originOf(chatId).isHere) return;
    final state = await _store.loadState(chatId);
    if (state == null) return;
    final project = state.project;
    final meta = await loadMeta(chatId);
    final settings = _repo.app;
    final windows = <String, int>{};
    for (final participant in <String?>{
      null,
      for (final doc in libraryOf(project).entries(CompletionKind.agent))
        if (AgentDefinition.mayPreferLlm(doc.name)) doc.name,
    }) {
      final window = _windowOf(
        meta,
        settings,
        project: project,
        participant: participant,
      );
      if (window != null) windows[participant ?? _ownWindow] = window;
    }
    // Through the document's turn, as a settings write is: the chat's
    // settings page may be writing it at the same time. The same windows
    // already there make no change, so nothing is written.
    await _atChat(
      chatId,
      (at) => _data.update(
        at,
        change: (doc) {
          final held = doc.rawOf(_windowsKey);
          if (held is Map &&
              held.length == windows.length &&
              windows.entries.every((e) => held[e.key] == e.value)) {
            return;
          }
          doc.putRaw(
            _windowsKey,
            windows,
            stamp: Stamp(
              at: clock.now().millisecondsSinceEpoch,
              by: _data.deviceId,
            ),
          );
        },
      ),
    );
  }

  /// Whether [used] tokens reach the Auto Compact share of chat [chatId]'s window.
  Future<bool> fillsContext(
    String chatId,
    int used, {
    String? participant,
  }) async {
    final limit = _repo
        .appAt(originOf(chatId))
        .compactsAt(await contextWindowOf(chatId, participant: participant));
    return limit != null && used >= limit;
  }

  /// Summarize the conversation through the backend; the answer is the pair a
  /// [CompactionRecord] is made of, or why there is none.
  Future<CompactOutcome> compact(
    ConversationRef conversation, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    required String? instructions,
    required String viewer,
  }) async {
    return _backend.compact(
      conversation,
      history: history,
      compactions: compactions,
      // The viewer is the room's agent, so the summarizer runs on its
      // preferred LLM where it has one.
      settings: await _turnSettings(conversation.chatId, participant: viewer),
      instructions: instructions,
      viewer: viewer,
    );
  }

  /// Append the record a compaction leaves, and load back what the log now says;
  /// the repository resets the session.
  Future<Chat> appendCompaction(
    ConversationRef conversation,
    ConversationCompaction marker,
  ) => _rethread(conversation, ChatRecord.compactionOf(marker));

  /// The agent's preferred LLM wins where it is available, then the chat's own
  /// choice, else the app default, else whatever the backend picks; never mix
  /// halves. A built-in project's spec answers for its profile, memory and
  /// workspace, with the chat's takes on top.
  Future<TurnSettings> _turnSettings(
    String chatId, {
    String? participant,
    GoalReader? goal,
    PlanReader? plan,
  }) async {
    final origin = originOf(chatId);
    final settings = _repo.appAt(origin);
    // Hiding the composer is not the only way a turn starts: a resume, a
    // paired device or a trigger reaches here too.
    final state = await loadState(chatId);
    if (state?.imported ?? false) {
      throw StateError("an imported chat runs nothing until it is enabled");
    }
    final meta = await loadMeta(chatId);
    final project = await projectOf(chatId);
    final builtIn = builtinProjectOf(project);
    final disabled = {...builtIn?.disabled ?? const <AgentCapability>{}};
    // A headless chat (a reminder's) drops `ask_user` and `task`: nobody is
    // there to answer.
    if (meta.headless == true) {
      disabled
        ..add(AgentCapability.ask)
        ..add(AgentCapability.task);
    }
    final projectSettings = _projectAt(origin, project);
    // The project's own, not inherited: another project's work is elsewhere.
    final folder = _foldersOf(project).of(projectSettings.projectFolder);
    // Whether Omada runs, resolved once by [omadaFor]: a built-in's answer is
    // its spec, a user project's its toggle, and the default project's is
    // false.
    final omada = omadaFor(project, projectOmada: projectSettings.omada);
    // The instructions the turn runs under, resolved by
    // [BuiltinProject.turnInstructions] for a built-in and
    // [BuiltinProject.turnInstructionsForUserProject] for a user project.
    var instructions = builtIn != null
        ? builtIn.turnInstructions(omada: omada)
        : BuiltinProject.turnInstructionsForUserProject(omada: omada);
    if (isOfflineProject(project)) {
      instructions = (
        note: [?instructions.note, offlineCopyNote].join("\n\n"),
        includesUser: true,
      );
      // A trigger set here would fire here, when the chat may be its own
      // device's again.
      disabled.add(AgentCapability.trigger);
    }
    final model = _modelFor(
      meta: meta,
      settings: settings,
      project: project,
      participant: participant,
    );
    return TurnSettings(
      model: model.modelId,
      provider: model.providerId,
      project: project,
      parentChat: state?.parent,
      imageProvider: settings.imageProviderId,
      imageModel: settings.imageModelId,
      imageQuality: settings.imageQuality,
      reasoningEffort: meta.reasoningEffort ?? settings.reasoningEffort,
      profile: profileUnder(builtIn, appProfile: settings.profile),
      memory:
          builtIn?.memory == MemoryPolicy.off ||
              meta.memoryOff == true ||
              projectSettings.memory == Tristate.off
          ? MemorySettings.off
          : await _resolveMemory(settings, project, projectSettings.memory),
      sharedWorkspace: builtIn?.sharedWorkspace ?? true,
      disabled: disabled,
      bundledInstructions: instructions.note,
      includesUserInstructions: instructions.includesUser,
      // The room fact beside the note it words; also what puts the roster tool
      // on the turn's list.
      omada: omada,
      // The project's own command variables, beside the app-level ones.
      environment: projectSettings.environment ?? const {},
      projectFolder: folder,
      policy: () => _policyOf(chatId, folder),
      goal: goal,
      plan: plan,
      turnMaxSteps: projectSettings.turnMaxSteps ?? settings.turnMaxSteps,
      responseLength: settings.responseLength,
      capResponseLength: settings.capResponseLength,
      // The project's wording answers over the app's, like the step limit.
      tone: projectSettings.tone ?? settings.tone,
      citations: projectSettings.citations ?? settings.citations,
      madeUsingEntoli: settings.madeUsingEntoli,
    );
  }

  /// The model [participant] runs on: its preferred LLM where it is available,
  /// else the chat's own choice through [chatModelOf].
  ModelChoice _modelFor({
    required ChatMeta meta,
    required AppSettings settings,
    required String? project,
    String? participant,
  }) =>
      (participant == null
          ? null
          : preferredModelOf(
              participant: participant,
              library: libraryOf(project),
              settings: settings,
              here: _modelHere,
            )) ??
      chatModelOf(meta, settings, here: _modelHere);

  /// [chatId]'s permissions as the settings say now, the reader a turn's gate calls
  /// per call.
  Future<StandingPermissions> _policyOf(
    String chatId,
    ProjectFolder? folder,
  ) async {
    final origin = originOf(chatId);
    final settings = _repo.appAt(origin);
    final meta = await loadMeta(chatId);
    final project = await projectOf(chatId);
    final projectSettings = _projectAt(origin, project);
    // The default project's rules and writable roots are the app tier: they
    // apply to every project before its own, invisibly.
    final defaultProjectSettings = project == null
        ? projectSettings
        : _projectAt(origin, null);
    return StandingPermissions(
      // Chat rules first, then the project's, then the default project's; a
      // later rule wins only by strength (deny over ask over allow), and the
      // tiers break the tie. Each rule is stamped with its tier.
      permissions: [
        ...meta.permissions.map((r) => r.copyWith(origin: PermissionTier.chat)),
        ...projectSettings.permissions.map(
          (r) => r.copyWith(origin: PermissionTier.project),
        ),
        ...defaultProjectSettings.permissions.map(
          (r) => r.copyWith(origin: PermissionTier.defaultProject),
        ),
      ],
      // The project's writable roots, then the chat's own grants; once each, a
      // folder granted at two tiers being one grant.
      writableDirs: {
        ...meta.writableDirs,
        ...projectSettings.writableDirs,
        ...defaultProjectSettings.writableDirs,
        ...?folder?.writableDirs,
      }.toList(),
      sandboxed:
          meta.sandbox ??
          projectSettings.sandbox ??
          defaultProjectSettings.sandbox ??
          true,
      grants: {
        for (final grant in SandboxGrant.values)
          if (projectSettings.doc.read(grant.setting) ??
              defaultProjectSettings.doc.read(grant.setting) ??
              true)
            grant,
      },
      approveMode: meta.approveMode ?? settings.approveMode,
      classifier: (
        providerId: settings.classifierProviderId,
        modelId: settings.classifierModelId,
      ),
    );
  }

  /// Which memories a turn reads and writes, resolved by [memoryOwner] from
  /// [memory]; until a background model is picked nothing writes.
  Future<MemorySettings> _resolveMemory(
    AppSettings settings,
    String? project,
    Tristate memory,
  ) async {
    String? dir;
    if (settings.autoMemory) {
      dir = _config.memoryDir(project: memoryOwner(project, memory));
    }
    return MemorySettings(
      imports: settings.instructionImports,
      nested: settings.nestedInstructions,
      excludes: settings.instructionExcludes,
      autoMemory: settings.autoMemory,
      recall: settings.memoryRecall,
      extract: settings.memoryExtraction,
      agentTool: settings.memoryAgentTool,
      memoryDir: dir,
      bgModel: settings.memoryModelId,
      bgProvider: settings.memoryProviderId,
    );
  }

  /// Which TTL applies to a chat: its own choice wins, else the project's, else a
  /// built-in project's shipped default, else the app default.
  Future<TempChatTtl> _resolveTempTtl(String chatId, {String? project}) async {
    final meta = await loadMeta(chatId);
    if (meta.tempChatTtl != null) return meta.tempChatTtl!;
    final origin = originOf(chatId);
    final proj = project ?? await projectOf(chatId);
    return inheritedTempTtl(
      proj,
      own: _projectAt(origin, proj).tempChatTtl,
      app: _repo.appAt(origin).tempChatTtl,
    );
  }

  Future<String?> projectOf(String chatId) async => isMirrored(chatId)
      ? remote!.stateOf(chatId)!.project
      : await _store.projectOf(chatId);

  /// **The one place a user's message is made**: text, files and references are
  /// resolved here and never looked up again. [files] are already under the
  /// chat's `resources/`, saved by [saveAttachments] or carried over from the
  /// message a resend branches from. See "Skills and agents" in
  /// `packages/entoli_core/lib/model/skills-and-agents.md`.
  Message composeUserPrompt(
    String text, {
    String? project,
    List<MessagePart> files = const [],
    bool spoken = false,
    List<VoiceExchange> voiceContext = const [],
    MessageSender? sender,
  }) => Message(
    id: const Uuid().v4(),
    role: MessageRole.user,
    createdAt: DateTime.now(),
    // Files first, the order they are sent in and a resend rebuilds.
    parts: [
      ...files,
      MessagePart.text(text: text),
    ],
    // Only the user's own words name a member or a skill: what an agent or
    // the app said in their place is text.
    references: sender == null
        ? promptReferences(text, _libraryFor(project))
        : const [],
    spoken: spoken ? true : null,
    voiceContext: voiceContext.isEmpty ? null : voiceContext,
    sender: sender,
  );

  /// Save what the user attached and describe it as the parts that outlive the
  /// turn.
  Future<List<MessagePart>> saveAttachments(
    String chatId,
    List<Attachment> attachments,
  ) => Future.wait(
    attachments.map(
      (a) async => MessagePart.file(
        resource: await _store.saveResource(chatId, a.filename, a.bytes),
        filename: a.filename,
        mimeType: a.mimeType,
      ),
    ),
  );

  Future<Uint8List?> readResource(String chatId, String resource) =>
      _store.readResource(chatId, resource);

  Future<void> deleteResource(String chatId, String resource) =>
      _store.deleteResource(chatId, resource);

  /// One of this device's chats' own workspace, as a paired device reaches
  /// it.
  Future<ConfinedWorkspace> sharedWorkspace(String chatId) async =>
      ConfinedWorkspace(
        _config.fs,
        _config.workspaceDir(chatId, project: await projectOf(chatId)),
      );

  Future<String?> readPlan(String chatId) => _store.readPlan(chatId);

  /// A whole artifact as one zip; null where there is no artifact by that id.
  Future<Uint8List?> readArtifactZip(String chatId, String artifactId) =>
      _store.readArtifactZip(chatId, artifactId);

  /// Read [messageId] rather than the thread beside it that is on screen.
  Future<Chat> selectThread(Chat chat, String messageId) => _rethread(
    ConversationRef.chat(chat.state.id),
    ChatRecord.select(messageId: messageId),
  );

  /// Delete the thread [messageId] heads, and everything below it; a card on a
  /// call that went with it goes back to as shown.
  Future<Chat> deleteThread(Chat chat, String messageId) async {
    final now = await _rethread(
      ConversationRef.chat(chat.state.id),
      ChatRecord.rewind(messageId: messageId),
    );
    final id = chat.state.id;
    if (chat.cardStates.isEmpty || isMirrored(id)) return now;
    // Every thread's calls, not just the one on screen.
    final live = replayTree(await readRecords(id)).calls;
    return now.copyWith(cardStates: await cards.keepOnly(id, live));
  }

  /// Append a record that changes which thread is being read, and load back what
  /// the log now says; `replayTree` answers which messages a branch leaves live.
  Future<Chat> _rethread(
    ConversationRef conversation,
    ChatRecord record,
  ) async {
    await appendTo(conversation, [record]);
    final now = await openConversation(conversation);
    // A session is the conversation the model has seen, and which conversation
    // that is has just changed.
    await _backend.resetSession(conversation);
    return now;
  }

  Future<void> abort(ConversationRef conversation) =>
      _backend.abort(conversation);

  /// Stop everything running in [chatId], its sub-agents included.
  Future<void> abortChat(String chatId) => _backend.abortChat(chatId);

  Future<void> deleteChat(String id) async {
    if (isMirrored(id)) {
      await remote!.delete(id);
      _mirrorDrafts.remove(id);
    } else {
      await deleteHere(id);
    }
  }

  /// What this device holds of [id]: the chat, or the copy of a paired device's.
  Future<void> deleteHere(String id) => _whileDeleting([id], () async {
    cards.forget(id);
    await _backend.disposeChat(id);
    // In the chat's turn: a settings write already in it lands first.
    await _documentTurns.run((chat: id), () async {
      final project = await _store.projectOf(id);
      await _data.remove(
        SettingAddress.chat(SettingsOrigin.here, id, project: project),
      );
      await _foldersOf(
        project,
      ).reap(under: _config.workspaceDir(id, project: project));
      await _store.delete(id);
    });
    _changes.add(Deleted(id));
  });

  Future<void> deleteAllChats() async {
    final chats = await listChats();
    await Future.wait(chats.map((c) => deleteChat(c.id)));
  }

  /// Delete every expired chat except [exceptId]; one that cannot be deleted is
  /// said and left for the next sweep, since startup waits on this and one
  /// stuck chat must not keep the app from opening.
  Future<void> sweepExpired({String? exceptId}) async {
    final chats = await listChats();
    await Future.wait([
      for (final c in chats)
        if (c.id != exceptId && c.isExpired())
          deleteChat(c.id).catchError(
            (Object e) => logFailure("chats", "expired ${c.id} kept", e),
          ),
    ]);
  }

  /// Keep an expired chat by turning its TTL off and clearing the anchor and
  /// expiry.
  Future<ChatState> keepExpiredChat(String chatId, ChatState state) async {
    final meta = await loadMeta(chatId);
    await saveMeta(chatId, meta..tempChatTtl = TempChatTtl.off);
    return saveState(
      state.copyWith(tempTtlSince: null, tempTtlExpiresAt: null),
    );
  }

  /// Pin a chat; pinned chats cannot be temporary, so the TTL override is set to
  /// off even when it already resolved to off.
  Future<ChatState> pinChat(String chatId, ChatState state) =>
      keepExpiredChat(chatId, state.copyWith(pinned: true));

  /// Unpin a chat; the TTL override set by [pinChat] stays, so the chat remains
  /// non-temporary.
  Future<ChatState> unpinChat(String chatId, ChatState state) =>
      saveState(state.copyWith(pinned: false));

  /// Let an imported chat run; without [keepWorkspace] the files that came with
  /// it go first, so only the conversation is trusted.
  Future<ChatState> enableChat(
    String chatId,
    ChatState state, {
    required bool keepWorkspace,
  }) async {
    if (!keepWorkspace) {
      final dir = _config.fs.directory(
        _config.workspaceDir(chatId, project: await projectOf(chatId)),
      );
      if (dir.existsSync()) await dir.delete(recursive: true);
    }
    return saveState(state.copyWith(imported: false));
  }

  /// Answer an approval banner; an "always" answer writes the derived rule or
  /// directory to the tier it names before the turn's gate reads the policy.
  Future<void> respondApproval(
    String chatId,
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) async {
    if (r == ApprovalResponse.alwaysAllowChat ||
        r == ApprovalResponse.alwaysAllowProject) {
      // The chat or project can go mid-turn, or the disk refuse: the answer
      // must still reach the turn waiting on it.
      try {
        await _keepGrant(chatId, r, approval);
      } catch (error, stack) {
        logFailure(
          "perms",
          "keeping an always-allow for $chatId",
          error,
          stack,
        );
      }
    }
    await _backend.respondApproval(chatId, approvalId, r);
  }

  /// [approval]'s rule or directories written to the tier [r] names.
  Future<void> _keepGrant(
    String chatId,
    ApprovalResponse r,
    ToolApproval? approval,
  ) async {
    final deniedDirs = approval?.deniedDirs ?? const [];
    // A directory grant's "always" is the path: it becomes the tier's
    // writable directory; never over the app's own data.
    final dirs = [
      for (final d in deniedDirs)
        if (!pathsOverlap(_config.fs, d, _config.dataDir)) d,
    ];
    if (dirs.length < deniedDirs.length) {
      logFailure("perms", "refused a persisted grant over the app's data");
    }
    final rule = deniedDirs.isEmpty ? ruleFromApproval(approval) : null;
    if (rule == null && dirs.isEmpty) return;
    if (r == ApprovalResponse.alwaysAllowChat) {
      // Read fresh: the running turn may have written the TTL since.
      final meta = await loadMeta(chatId);
      final grant = _grant(meta.permissions, meta.writableDirs, rule, dirs);
      if (grant == null) return;
      await saveMeta(
        chatId,
        meta
          ..permissions = grant.rules
          ..writableDirs = grant.dirs,
      );
    } else {
      final project = await projectOf(chatId);
      final settings = projectSettings(project);
      final grant = _grant(
        settings.permissions,
        settings.writableDirs,
        rule,
        dirs,
      );
      if (grant == null) return;
      await saveProjectSettings(
        project,
        settings
          ..permissions = grant.rules
          ..writableDirs = grant.dirs,
      );
    }
  }

  /// [rules] and [dirs] with [rule] and [newDirs] added, or null where they are
  /// already held.
  static ({List<PermissionRule> rules, List<String> dirs})? _grant(
    List<PermissionRule> rules,
    List<String> dirs,
    PermissionRule? rule,
    List<String> newDirs,
  ) {
    final addRule = rule != null && !rules.contains(rule);
    final fresh = [
      for (final d in newDirs)
        if (!dirs.contains(d)) d,
    ];
    if (!addRule && fresh.isEmpty) return null;
    return (rules: [...rules, if (addRule) rule], dirs: [...dirs, ...fresh]);
  }

  Future<void> respondQuestions(
    String chatId,
    String requestId,
    List<String?> answers,
  ) => _backend.respondQuestions(chatId, requestId, answers);
}

/// The model a chat's turns run on: its own choice, else the app default, never
/// mixed halves; a choice [here] says is not here is passed by. A null model
/// under a provider is that provider's own Default entry, not no choice at all.
ModelChoice chatModelOf(
  ChatMeta meta,
  AppSettings settings, {
  bool Function(ModelChoice pick) here = _everywhere,
}) {
  if (meta.provider case final provider?) {
    final own = (
      modelId: meta.model,
      providerId: settings.providerNow(provider),
    );
    if (here(own)) return own;
  } else if (meta.model case final model?) {
    return (modelId: model, providerId: null);
  }
  return (
    modelId: settings.defaultModelId,
    providerId: settings.defaultProviderId,
  );
}

/// The model agent [participant] prefers, where [library] holds its file and
/// its `metadata: preferred-llm` names a model that can run [here]; null
/// otherwise, so the chat's own model stands.
ModelChoice? preferredModelOf({
  required String participant,
  required PromptLibrary library,
  required AppSettings settings,
  bool Function(ModelChoice pick) here = _everywhere,
}) {
  if (!AgentDefinition.mayPreferLlm(participant)) return null;
  final preferred = AgentDefinition.of(
    library.find(CompletionKind.agent, participant),
  ).preferredLlm;
  if (preferred == null) return null;
  final choice = (
    providerId: settings.providerNow(preferred.providerId),
    modelId: preferred.modelId,
  );
  return here(choice) ? choice : null;
}

bool _everywhere(ModelChoice _) => true;

/// The key a chat's settings document holds the windows its home device
/// resolved under, by participant with [_ownWindow] for the chat's own model:
/// a fact about the machine the chat runs on, not a setting.
const _windowsKey = "contextWindows";
const _ownWindow = "*";

/// [meta]'s published window for [participant], or for the chat's own model
/// where that user has none; null where none was published.
int? _publishedWindow(ChatMeta meta, String? participant) {
  final windows = meta.doc.rawOf(_windowsKey);
  if (windows is! Map) return null;
  final window = windows[participant ?? _ownWindow] ?? windows[_ownWindow];
  return window is int ? window : null;
}
