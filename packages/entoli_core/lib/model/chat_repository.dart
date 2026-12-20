import "dart:async";
import "server_prompts.dart";
import "dart:math" show min;
import "dart:typed_data";

import "package:file/file.dart" show FileSystemException;
import "package:uuid/uuid.dart";

import "config.dart";
import "confined_workspace.dart";
import "log.dart";
import "agent_backend.dart";
import "app_settings.dart";
import "builtin_project.dart";
import "chat_card_states.dart";
import "chat_log.dart";
import "chat_meta.dart";
import "chat_store.dart";
import "chat_title.dart";
import "documents.dart";
import "goal.dart";
import "models.dart";
import "permission.dart";
import "project.dart";
import "wired_skill.dart";
import "project_folder.dart";
import "project_settings.dart";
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

/// What changed on disk, as [ChatRepository.changes] reports it. The sync
/// layer's whole view of this device: everything a mirror needs to follow.
///
/// The repository knows nothing about who listens; the stream is broadcast,
/// and nobody subscribed is the ordinary case for every test that predates
/// sync.
sealed class RepoEvent {
  const RepoEvent();
}

/// The chats this device mirrors from a paired one, as [ChatRepository] routes
/// them: reads answer from what the mirror holds, writes go to the chat's home
/// device and complete once it has echoed them back. The sync hub's, set on
/// attach; everything above the repository reads a mirrored chat the way it
/// reads a local one.
abstract interface class RemoteChats {
  /// The mirror's head, or null where [chatId] is not a mirror.
  ChatState? stateOf(String chatId);
  Chat? chatOf(String chatId);
  ChatMeta? metaOf(String chatId);
  Future<ChatState> saveState(ChatState state, {required bool reanchor});
  Future<void> saveMeta(String chatId, ChatMeta meta);
  Future<void> retitle(String chatId, String title);
  Future<void> delete(String chatId);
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
  const MetaChanged(this.chatId, this.meta);

  final String chatId;
  final ChatMeta meta;
}

/// A chat's dynamic cards moved: the whole `sm.json`, which is small.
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

/// A project made or deleted. The chats a deletion took with it are in the
/// list this sends a mirror again, not a [Deleted] each.
class ProjectsChanged extends RepoEvent {
  const ProjectsChanged({this.deleted = const []});

  /// The chats a deletion took.
  final List<String> deleted;
}

/// A project's own settings were saved.
class ProjectSettingsChanged extends RepoEvent {
  const ProjectSettingsChanged(this.project);

  final String? project;
}

/// The UI's door to storage and the agent. Resolves which model a chat runs
/// on, and owns which thread of a conversation is being read. The turn itself
/// is accumulated and saved by `ChatController` as events arrive.
class ChatRepository {
  ChatRepository(
    this._store,
    this._backend,
    this._settings,
    this._config, {
    PromptLibrary Function(String? project)? libraryFor,
    ProjectFolders Function(String? project)? projectFolders,
    this.serverPrompts = const NoServerPrompts(),
    this._modelHere,
  }) : _libraryFor = libraryFor ?? ((_) => PromptLibrary.empty),
       _foldersOf = projectFolders ?? ((_) => const ProjectFolders.none());

  final ChatStore _store;

  /// The shell's, per project: [Shell.projectFolders].
  final ProjectFolders Function(String? project) _foldersOf;
  final AgentBackend _backend;

  /// Read on use, not captured: the app default changes while this lives.
  final AppSettings Function() _settings;

  /// Whether a chat's own pick names a model that is here; see [chatModelOf].
  final bool Function(ModelChoice pick)? _modelHere;

  /// Where project settings live. Read on use, like [_settings].
  final AppConfig _config;

  /// Resolves the library a message's references are composed against, by
  /// project. See [composeUserPrompt].
  final PromptLibrary Function(String? project) _libraryFor;

  /// Where a `/server:prompt` is fetched before its message is composed.
  final ServerPrompts serverPrompts;

  late final _write = RenameWriter(_config.fs);

  /// The skills and agents a turn in [project] can name.
  PromptLibrary libraryOf(String? project) => _libraryFor(project);

  final _changes = StreamController<RepoEvent>.broadcast();

  RemoteChats? remote;

  /// Whether [chatId] is a paired device's, and runs there.
  bool isMirrored(String chatId) => remote?.stateOf(chatId) != null;

  /// Everything written through this repository, as it lands.
  Stream<RepoEvent> get changes => _changes.stream;

  Future<List<ChatState>> listChats() => _store.list();

  /// Which of [chats]' projects run Omada, for a paired device to style them.
  List<String> omadaProjects(Iterable<ChatState> chats) => [
    for (final project in {for (final c in chats) c.project})
      if (project != null &&
          omadaFor(
            project,
            projectOmada: ProjectSettings.load(_config, project: project).omada,
          ))
        project,
  ];

  /// Make a chat and write it. **Callers create one only when there is
  /// something to put in it** — the new-chat screen as the first message is
  /// sent, voice mode on the way in, a reminder as it fires — so a screen
  /// nobody used leaves nothing behind. See "Starting a chat, and naming it".
  ///
  /// The model is deliberately not pinned: a chat with nothing in its
  /// `meta.json` follows the app default wherever it moves. [project] is,
  /// because it is where the chat's files go — null is the default project.
  /// [meta] is the settings it should run its first turn under, for a caller
  /// that decided them before there was a chat to hang them on — the reminder
  /// that pins `approveMode`, and the new-chat screen's own settings page.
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
    // from its first `saveState`, and a meta written before that goes under
    // the default project whatever [project] says. With none, this write is
    // the anchored one below over again.
    if (meta != null && !meta.isEmpty) {
      await _store.saveState(chat.state);
      await _store.saveMeta(chat.state.id, meta);
    }
    return chat.copyWith(state: await saveState(chat.state));
  }

  /// Copy [from]'s conversation into [into], an empty chat: [forkOf] it, so
  /// the turn under way is left out, with the files attached to it saved
  /// again under [into]'s own `resources/`.
  Future<void> forkInto(String from, String into, ForkSource fork) async {
    Future<MessagePart> copied(MessagePart part) async => part is FilePart
        ? part.copyWith(resource: await _copyResource(from, into, part))
        : part;
    final messages = await Future.wait([
      for (final message in forkOf(fork.conversation))
        Future.wait(
          message.parts.map(copied),
        ).then((parts) => message.copyWith(parts: parts)),
    ]);
    await append(into, forkRecords(messages, fork.compactions));
  }

  /// [part]'s file saved under [into], or its old name where it is gone:
  /// the projection names a file it cannot load.
  Future<String> _copyResource(String from, String into, FilePart part) async {
    final bytes = await _store.readResource(from, part.resource);
    return bytes == null
        ? part.resource
        : _store.saveResource(into, part.filename, bytes);
  }

  Future<List<String>> listProjects() => _store.listProjects();

  /// Whether [project] — null the default — is one there is, for a caller
  /// naming one from outside: the default and the built-ins always are, a
  /// user's while its directory is.
  Future<bool> isProject(String? project) async =>
      project == null ||
      isBuiltinProject(project) ||
      (await listProjects()).contains(project);

  /// A name the user may create: [isProjectName] is the gate, and the app's
  /// own projects — the default's and the built-ins' — are not among them.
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
    for (final id in deleted) {
      await _backend.disposeChat(id);
    }
    await _foldersOf(
      name,
    ).reap(under: _config.projectWorkspaceDir(project: name));
    await _store.deleteProject(name);
    _changes.add(ProjectsChanged(deleted: deleted));
  }

  /// File a chat under another project. Its own workspace travels with it; the
  /// shared one it can reach is the new project's from the next turn on. A
  /// turn still running is ended first — it holds the directories that are
  /// about to move, and the next command it ran would quietly remake them
  /// under the project it left. The shell it stood in ends with the move, for
  /// the project it left: the next turn starts one in the new one.
  Future<void> moveChat(String chatId, String? project) async {
    final from = await _store.projectOf(chatId);
    if (from != project) {
      await abortChat(chatId);
      _backend.closeChatShell(chatId, project: from);
    }
    await _store.moveChat(chatId, project);
    if (from != project) {
      await _foldersOf(
        project,
      ).repair(under: _config.workspaceDir(chatId, project: project));
    }
    _changes.add(Moved(chatId, project));
  }

  /// The chats a report kept from the last launch would wake: nothing else
  /// opens them, and a room hears what is kept as it loads.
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

  /// [conversation] as a room holds it: the chat, or a sub-agent's
  /// transcript under the chat's state, which says the project its turns run
  /// in and which a sub-agent's room never writes.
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

  /// Add to [conversation]'s log: the chat's, or a sub-agent's transcript,
  /// held by the backend's feed while it runs.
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

  /// Write `state.json` and the directories under it. Called at the head of
  /// every turn, not only the first, and from the TTL propagation helpers when
  /// a setting change re-anchors chats. The conversation is deliberately not
  /// written here: it arrives as records, through [append].
  ///
  /// Also maintains the chat's TTL anchor: the resolved TTL is recomputed on
  /// every save so widening the app/project window extends an existing chat
  /// from its original anchor. `tempTtlSince` is set once when the TTL is
  /// enabled and cleared when it goes back to off; `tempTtlExpiresAt` is
  /// `since + duration`, recomputed each save.
  ///
  /// [reanchor] resets `tempTtlSince` to now when the TTL is non-off, rather
  /// than preserving an existing anchor. Used by the propagation helpers when a
  /// setting change is the source of truth — flipping the app TTL on should
  /// anchor every chat to now, not keep one from 23h ago. The turn path leaves
  /// it false: a turn does not change the TTL, so the anchor is preserved.
  ///
  /// Returns what was written, anchor and all, since it is not what was passed
  /// in and a caller showing the chat has to draw the difference.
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
    // [setPullRequests]': the list, a room and a paired device each hold a
    // copy from before the last of either.
    final written = await _update(
      state.id,
      (saved) => anchored.copyWith(
        title: saved?.title ?? state.title,
        pullRequests: saved?.pullRequests ?? state.pullRequests,
      ),
    );
    return written!;
  }

  /// The one way a chat's pull requests are written. Onto what is on disk:
  /// the chat may have been renamed, or deleted, while they were looked up.
  Future<void> setPullRequests(String chatId, List<PullRequest> found) =>
      _update(chatId, (saved) => saved?.copyWith(pullRequests: found));

  /// [ChatStore.updateState], and the word of it. The whole state, which is
  /// what a mirror is sent.
  Future<ChatState?> _update(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  ) async {
    final written = await _store.updateState(chatId, change);
    if (written != null) _changes.add(StateChanged(written));
    return written;
  }

  /// Re-anchor one chat to now: what was written, null where it has no state.
  Future<ChatState?> reanchorTtl(String chatId) async {
    final state = remote?.stateOf(chatId) ?? await loadState(chatId);
    return state == null ? null : saveState(state, reanchor: true);
  }

  /// Re-anchor every chat in a project to now, so a project-level TTL change
  /// is reflected immediately. Null is the default project.
  Future<void> reanchorProjectTtl(String? project) async {
    final chats = await listChats();
    await Future.wait([
      for (final c in chats.where((c) => c.project == project))
        saveState(c, reanchor: true),
    ]);
  }

  /// Re-anchor every chat, in every project, to now. Called when the app-level
  /// TTL changes.
  Future<void> reanchorAllTtl() async {
    final chats = await listChats();
    await Future.wait(chats.map((c) => saveState(c, reanchor: true)));
  }

  /// Add to a chat's log. What a running turn does with everything it produces,
  /// and the only way a conversation is written.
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
  /// another's: a device restored from another's backup has its chats' ids.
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

  /// A title change on its own — the title and nothing else. The conversation
  /// is deliberately not written: a turn may still be adding to it.
  Future<void> retitle(String chatId, String title) async {
    if (isMirrored(chatId)) return remote!.retitle(chatId, title);
    // Onto what is on disk: the caller's copy is older than the turn writing
    // beside it.
    await _update(chatId, (saved) => saved?.copyWith(title: title));
  }

  /// A name for a new chat, from the first thing said in it. Null when no
  /// title provider is configured: naming chats is off, and this one keeps the
  /// name it was created with. A provider named without a model resolves to
  /// its light default in the backend.
  ///
  /// A `!` message names nothing either. It is not a thing said, and it is the
  /// one turn the user routed away from a model — in a chat that may have no
  /// provider configured at all. A `invocation: callback` skill is the same:
  /// a callback turn is not a thing said, and naming one is a model call on
  /// the turn the user routed away from a model — except `/goal`'s, whose
  /// objective is what the chat is about.
  Future<String?> suggestTitle(String text) async {
    final settings = _settings();
    final provider = settings.titleProviderId;
    final model = settings.titleModelId;
    if (provider == null || text.trim().isEmpty) return null;
    if (shellBypassCommand(text) != null) return null;
    // A goal names its chat by the objective: it is the one callback that is
    // a thing said, and the slash and the name are not part of what.
    var said = text;
    if (wiredSkillFromText(text) case final wired?) {
      if (wired.skill != WiredSkill.goal) return null;
      if (goalCommandOf(wired.arguments) case GoalSet(:final objective)) {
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
      ReplySuggester.from(_settings(), _backend);

  Future<ChatMeta> loadMeta(String chatId) async =>
      remote?.metaOf(chatId) ?? await _store.loadMeta(chatId);

  Future<void> saveMeta(String chatId, ChatMeta meta) async {
    if (isMirrored(chatId)) return remote!.saveMeta(chatId, meta);
    await _store.saveMeta(chatId, meta);
    _changes.add(MetaChanged(chatId, meta));
  }

  /// Make what this device holds of a paired device's chat what it was told:
  /// the copy's own write, so it is nobody's change to hear of.
  Future<void> saveCopy(ChatState state, ChatMeta meta) async {
    await _store.saveState(state);
    final local = await _store.loadMeta(state.id);
    local.takeNewer(meta, yielding: true);
    await _store.saveMeta(state.id, local);
  }

  /// Everything this device kept of [deviceId]'s chats.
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
      ProjectSettings.load(_config, project: project);

  Future<void> saveProjectSettings(
    String? project,
    ProjectSettings settings,
  ) async {
    await settings.save(_config, project: project);
    _changes.add(ProjectSettingsChanged(project));
  }

  Future<ChatState?> loadState(String chatId) => _store.loadState(chatId);

  /// The chat's raw log, in order — what [openChat] replays and discards. The
  /// sync layer streams these to a mirror asking to follow from where it
  /// already is.
  Future<List<ChatRecord>> readRecords(String chatId) =>
      _store.readRecords(chatId);

  /// [chatId]'s background jobs.
  ChatShellJobs jobsOf(String chatId) => _backend.jobsOf(chatId);

  /// What [conversation]'s background work has reported.
  ChatInbox inboxOf(ConversationRef conversation) =>
      _backend.inboxOf(conversation);

  /// Every running sub-agent's appends to its transcript, as they land.
  Stream<SubAgentAppend> get subAgentAppends => _backend.subAgents.appends;

  /// Sub-agent [agentId]'s transcript: what memory holds while it runs, the
  /// file once it is over. Read whole and then followed through
  /// [subAgentAppends].
  Future<List<ChatRecord>> subAgentRecords(
    String chatId,
    String agentId,
  ) async =>
      _backend.subAgents.held(chatId, agentId) ??
      await _store.readSubAgentRecords(chatId, agentId);

  /// [history] is what was said before this prompt, for a backend that is not
  /// holding the chat's session — see `AgentBackend.sendPrompt`. It comes from
  /// the caller rather than being read back here: the turn's own records are
  /// still on their way to the store.
  ///
  /// [replaces] says the turn stands in for one already in the conversation —
  /// beside it as a thread, or in place of it — so the session the backend
  /// holds is a conversation this prompt does not continue. It rides with the
  /// prompt for the reason [history] does: a separate "forget what you were
  /// told" call is one a caller can forget, and forgetting it is silent, the
  /// model answering fluently from the turn the user has just left.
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
      settings: await _turnSettings(conversation.chatId, goal: goal),
      steers: steers,
    );
  }

  /// Carry on the turn [history] ends in — see `AgentBackend.resumeTurn`. It
  /// runs under whatever the chat's settings are now, not whatever they were
  /// when the turn was cut off: the same rule an edit or a regenerate follows.
  Stream<AgentEvent> resumeTurn(
    ConversationRef conversation, {
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    required String participant,
    SteerInbox? steers,
    GoalReader? goal,
  }) async* {
    yield* _backend.resumeTurn(
      conversation,
      history: history,
      compactions: compactions,
      participant: participant,
      settings: await _turnSettings(conversation.chatId, goal: goal),
      steers: steers,
    );
  }

  /// The context chat [chatId]'s model reads: its own window held to Total
  /// Context, or Total Context where the catalog does not know it.
  Future<int> contextWindowOf(String chatId) async {
    final settings = _settings();
    final window = _backend.contextWindowOf(
      chatModelOf(await loadMeta(chatId), settings, here: _modelHere),
    );
    return window == null
        ? settings.totalContext
        : min(window, settings.totalContext);
  }

  /// Whether [used] tokens reach the Auto Compact share of chat [chatId]'s
  /// window, past which a conversation in it compacts on its own.
  Future<bool> fillsContext(String chatId, int used) async {
    final settings = _settings();
    if (!settings.autoCompact) return false;
    return used >=
        settings.autoCompactPercent * await contextWindowOf(chatId) ~/ 100;
  }

  /// Summarize the conversation through the backend, resolved under the same
  /// settings a turn in this chat would run. The boundary is the one the
  /// summarizer actually read to — the caller's last message, or newer after
  /// a ladder halve — and the answer is the pair a [CompactionRecord] is made
  /// of, or why there is none.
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
      settings: await _turnSettings(conversation.chatId),
      instructions: instructions,
      viewer: viewer,
    );
  }

  /// Append the record a compaction leaves, and load back what the log now
  /// says — [CompactionRecord] through [_rethread], the same walk a thread
  /// change takes, session rebuild included. One caller cannot forget the
  /// reset: the repository is the one place a session is told what the
  /// conversation is.
  Future<Chat> appendCompaction(
    ConversationRef conversation,
    ConversationCompaction marker,
  ) => _rethread(conversation, ChatRecord.compactionOf(marker));

  /// The chat's own choice wins, else the app default, else whatever the
  /// backend picks. Never mix halves: a chat's model under the app default's
  /// provider is not a combination anyone asked for.
  ///
  /// Where the chat is in a built-in project, the project's spec answers for
  /// its profile, its memory and its workspace, and the takes on top — a
  /// headless turn's, where it parks on nothing — so a turn in one runs under
  /// whatever the app ships it with, whatever the settings say. A chat's own
  /// `memoryOff` is one of those takes: it turns the subsystem off for this
  /// chat alone, and where the project already took it away it cannot be given
  /// it back from here. `headless` is the other: a chat nobody watches (a
  /// reminder's) drops `ask_user` and `task`, since nobody is there to answer.
  Future<TurnSettings> _turnSettings(String chatId, {GoalReader? goal}) async {
    final settings = _settings();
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
    if (meta.headless == true) {
      disabled
        ..add(AgentCapability.ask)
        ..add(AgentCapability.task);
    }
    final projectSettings = ProjectSettings.load(_config, project: project);
    // The project's own, not inherited: another project's work is elsewhere.
    final folder = _foldersOf(project).of(projectSettings.projectFolder);
    // Whether Omada runs, resolved once by [omadaFor]: a built-in's answer is
    // its spec, a user project's its toggle, and the default project's is
    // false. In an Omada-on project, members are brought in by mentioning
    // them — their turn follows — so the `task` relay has no job left. The
    // capability mechanism drops it from the tool list and the prompt
    // together.
    final omada = omadaFor(project, projectOmada: projectSettings.omada);
    if (omada) disabled.add(AgentCapability.task);
    // The instructions the turn runs under — the room contract where Omada is
    // on and the project ships no note of its own — resolved by
    // [BuiltinProject.turnInstructions] for a built-in and
    // [BuiltinProject.turnInstructionsForUserProject] for a user project,
    // with the user's own files read after the note where the answer says so.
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
    final model = chatModelOf(meta, settings, here: _modelHere);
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
          : await _resolveMemory(settings, project),
      sharedWorkspace: builtIn?.sharedWorkspace ?? true,
      disabled: disabled,
      bundledInstructions: instructions.note,
      includesUserInstructions: instructions.includesUser,
      // The room fact beside the note it words — also what puts the roster
      // tool on the turn's list, [bundledInstructions] being wording, not a
      // gate.
      omada: omada,
      // The project's own command variables, beside the app-level ones.
      environment: projectSettings.environment ?? const {},
      projectFolder: folder,
      policy: () => _policyOf(chatId, folder),
      goal: goal,
      turnMaxSteps: projectSettings.turnMaxSteps ?? settings.turnMaxSteps,
      responseLength: settings.responseLength,
      capResponseLength: settings.capResponseLength,
      // The project's wording answers over the app's, like the step limit.
      tone: projectSettings.tone ?? settings.tone,
      citations: projectSettings.citations ?? settings.citations,
    );
  }

  /// [chatId]'s permissions as the settings say now, the reader a turn's gate
  /// calls per call. Cheap: the project files are held in memory, and the
  /// chat's meta is one small read.
  Future<StandingPermissions> _policyOf(
    String chatId,
    ProjectFolder? folder,
  ) async {
    final settings = _settings();
    final meta = await loadMeta(chatId);
    final project = await projectOf(chatId);
    final projectSettings = ProjectSettings.load(_config, project: project);
    // The default project's rules and writable roots are the app tier: they
    // apply to every project before its own, invisibly.
    final defaultProjectSettings = project == null
        ? projectSettings
        : ProjectSettings.load(_config);
    return StandingPermissions(
      // Chat rules first, then the project's, then the default project's:
      // a later rule wins only by strength (deny over ask over allow), and
      // the tiers break the tie. Each rule is stamped with the tier it was
      // read from — what the outcome recorded on a call's result names —
      // and copyWith keeps the stamp through the merge.
      permissions: [
        ...meta.permissions.map((r) => r.copyWith(origin: PermissionTier.chat)),
        ...projectSettings.permissions.map(
          (r) => r.copyWith(origin: PermissionTier.project),
        ),
        ...defaultProjectSettings.permissions.map(
          (r) => r.copyWith(origin: PermissionTier.defaultProject),
        ),
      ],
      // The project's writable roots — its work folders, granted up front —
      // and the chat's own grants, where an `add_directory` always answer
      // lands; once each, a folder granted at two tiers being one grant. The
      // turn drops what grants nothing on this machine. A rule's writes are
      // the agent's to apply, to the commands that rule matches.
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

  /// Which memories a turn reads and writes: the app-level gates over which
  /// project's store answers. A non-default project set to [Tristate.on]
  /// keeps a store of its own; every other chat shares the default project's.
  /// Both halves of the background model travel together or not at all, and
  /// until one is picked nothing in the subsystem writes. With the master
  /// off there is no store and the value carries nothing, but it is built
  /// rather than skipped: the AGENTS.md files a turn reads do not ride on it.
  Future<MemorySettings> _resolveMemory(
    AppSettings settings,
    String? project,
  ) async {
    String? dir;
    if (settings.autoMemory) {
      var owner = project;
      if (owner != null &&
          ProjectSettings.load(_config, project: owner).memory != Tristate.on) {
        owner = null;
      }
      dir = _config.memoryDir(project: owner);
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

  /// Which TTL applies to a chat: its own choice wins, else the project's, else
  /// a built-in project's shipped default, else the app default. [project] is
  /// passed in by [saveState], which is holding the state it is about to write
  /// and so already knows; without it the answer is read back off disk.
  Future<TempChatTtl> _resolveTempTtl(String chatId, {String? project}) async {
    final meta = await loadMeta(chatId);
    if (meta.tempChatTtl != null) return meta.tempChatTtl!;
    final proj = project ?? await projectOf(chatId);
    return inheritedTempTtl(
      proj,
      own: ProjectSettings.load(_config, project: proj).tempChatTtl,
      app: _settings().tempChatTtl,
    );
  }

  /// Which project a chat's files are in.
  Future<String?> projectOf(String chatId) async => isMirrored(chatId)
      ? remote!.stateOf(chatId)!.project
      : await _store.projectOf(chatId);

  /// **The one place a user's message is made.** What they typed, the files it
  /// carries, and what its `/command` and `@agent` references meant when they
  /// sent it — resolved here, against the library as it is now, and never
  /// looked up again. A message built anywhere else would carry no references
  /// and quietly send the four characters the user typed; see "Commands and
  /// agents" in `packages/entoli_core/lib/model/AGENTS.md`.
  ///
  /// [files] are already under the chat's `resources/`: the composer saves what
  /// it is holding with [saveAttachments] first, and a resend passes on the
  /// parts the message it branches from already had. [spoken] is a say from
  /// voice mode: see [Message.spoken], and [voiceContext] what was said
  /// around it.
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
  /// turn. Only the composer has bytes to save: a message being resent already
  /// has its parts and passes those along instead.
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

  /// A whole artifact as one zip — what a peer's `resourceRequest` naming one
  /// is answered with. Null where there is no artifact by that id.
  Future<Uint8List?> readArtifactZip(String chatId, String artifactId) =>
      _store.readArtifactZip(chatId, artifactId);

  /// Read [messageId] rather than the thread beside it that is on screen.
  Future<Chat> selectThread(Chat chat, String messageId) => _rethread(
    ConversationRef.chat(chat.state.id),
    ChatRecord.select(messageId: messageId),
  );

  /// Delete the thread [messageId] heads, and everything below it. The last one
  /// at a branch can go too: what is left is the conversation cut off there,
  /// which is what this record meant before there were threads.
  /// A card on a call that went with it goes back to as shown, its state
  /// dropped.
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

  /// Append a record that changes which thread is being read, and load back
  /// what the log now says. Reading it again rather than working it out here:
  /// which messages a branch leaves live is `replayTree`'s to answer, and a
  /// second version of that walk is a second version to disagree.
  Future<Chat> _rethread(
    ConversationRef conversation,
    ChatRecord record,
  ) async {
    await appendTo(conversation, [record]);
    final now = await openConversation(conversation);
    // A session is the conversation the model has seen, and which conversation
    // that is has just changed — markers included, since a rewind past one
    // un-applies it.
    await _backend.resetSession(conversation);
    return now;
  }

  Future<void> abort(ConversationRef conversation) =>
      _backend.abort(conversation);

  /// Stop everything running in [chatId], its sub-agents included.
  Future<void> abortChat(String chatId) => _backend.abortChat(chatId);

  Future<void> deleteChat(String id) =>
      isMirrored(id) ? remote!.delete(id) : deleteHere(id);

  /// What this device holds of [id]: the chat, or the copy kept of a paired
  /// device's.
  Future<void> deleteHere(String id) async {
    cards.forget(id);
    await _backend.disposeChat(id);
    final project = await _store.projectOf(id);
    await _foldersOf(
      project,
    ).reap(under: _config.workspaceDir(id, project: project));
    await _store.delete(id);
    _changes.add(Deleted(id));
  }

  Future<void> deleteAllChats() async {
    final chats = await listChats();
    await Future.wait(chats.map((c) => deleteChat(c.id)));
  }

  /// Delete every expired chat except [exceptId] (the one currently open, which
  /// is handled by the on-open prompt). Called at startup and on a 30-minute
  /// timer. One that cannot be deleted — a workspace file a container left
  /// owned by another user — is said and left for the next sweep: startup
  /// waits on this, and one stuck chat must not keep the app from opening.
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

  /// Keep an expired chat by turning its TTL off — overriding any project/app
  /// setting — and clearing the anchor and expiry. The on-open prompt's "keep"
  /// answer; the "delete" answer is [deleteChat]. The TTL override lives here
  /// beside [saveState]'s anchoring, so the rules about it stay in one place.
  Future<ChatState> keepExpiredChat(String chatId, ChatState state) async {
    final meta = await loadMeta(chatId);
    await saveMeta(chatId, meta..tempChatTtl = TempChatTtl.off);
    return saveState(
      state.copyWith(tempTtlSince: null, tempTtlExpiresAt: null),
    );
  }

  /// Pin a chat. Pinned chats sit under a "Pinned" heading in the sidebar and
  /// cannot be temporary: the TTL anchor is cleared and the chat's override is
  /// set to off so `saveState`'s resolution keeps it that way. The chat-level
  /// override is written even when it already resolved to off, so a later
  /// app/project change cannot revive the expiry under a pinned chat.
  Future<ChatState> pinChat(String chatId, ChatState state) =>
      keepExpiredChat(chatId, state.copyWith(pinned: true));

  /// Unpin a chat. The TTL override set by [pinChat] stays, so the chat remains
  /// non-temporary; the chat settings page offers the TTL combobox again, with
  /// `Off` selected, and the user can re-enable temporary from there.
  Future<ChatState> unpinChat(String chatId, ChatState state) =>
      saveState(state.copyWith(pinned: false));

  /// Let an imported chat run. Without [keepWorkspace] the files that came
  /// with it go first, so only the conversation is trusted.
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

  /// Answer an approval banner. An "always" answer derives the standing rule
  /// from the approval — the command's leading words, the file's directory, or
  /// the fetch's host; for a call leaving the sandbox, a no-sandbox rule for the
  /// same words — and writes it to the tier the answer names before the
  /// answer reaches the turn, whose gate reads the policy live, so its next
  /// call is covered. The `add_directory` banner carries its directory in
  /// `deniedDirs` instead: an "always" answer extends the tier's
  /// `writableDirs` and no rule is written. The project is the chat's own,
  /// read from the store — a UI snapshot may be from before a move.
  Future<void> respondApproval(
    String chatId,
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) async {
    if (r == ApprovalResponse.alwaysAllowChat ||
        r == ApprovalResponse.alwaysAllowProject) {
      final deniedDirs = approval?.deniedDirs ?? const [];
      // A directory grant's "always" is the path: it becomes the tier's
      // writable directory. Never over the app's own data — this door could
      // outlive the turn.
      final dirs = [
        for (final d in deniedDirs)
          if (!pathsOverlap(_config.fs, d, _config.dataDir)) d,
      ];
      if (dirs.length < deniedDirs.length) {
        logFailure("perms", "refused a persisted grant over the app's data");
      }
      final rule = deniedDirs.isEmpty ? ruleFromApproval(approval) : null;
      if (rule != null || dirs.isNotEmpty) {
        if (r == ApprovalResponse.alwaysAllowChat) {
          // Read fresh: the running turn may have written the TTL since.
          final meta = await _store.loadMeta(chatId);
          final grant = _grant(meta.permissions, meta.writableDirs, rule, dirs);
          if (grant != null) {
            await _store.saveMeta(
              chatId,
              meta
                ..permissions = grant.rules
                ..writableDirs = grant.dirs,
            );
            _changes.add(MetaChanged(chatId, meta));
          }
        } else {
          final project = await projectOf(chatId);
          final settings = ProjectSettings.load(_config, project: project);
          final grant = _grant(
            settings.permissions,
            settings.writableDirs,
            rule,
            dirs,
          );
          if (grant != null) {
            await (settings
                  ..permissions = grant.rules
                  ..writableDirs = grant.dirs)
                .save(_config, project: project);
          }
        }
      }
    }
    await _backend.respondApproval(chatId, approvalId, r);
  }

  /// [rules] and [dirs] with [rule] and [newDirs] added, or null where they
  /// already hold them: two banners over the same call derive the same grant,
  /// and pressing Always twice should not stack copies.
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

/// The model a chat's turns run on: its own choice, else the app default.
/// Never mixed halves: a chat's model under the app default's provider is not
/// a combination anyone asked for. The provider decides whose choice it is,
/// since a null model under a provider is that provider's own Default entry
/// in the picker — reading it as no choice at all sent the turn to whatever
/// the app default named instead. A choice [here] says is not here is passed
/// by for the app default, as the app's own model settings pass theirs by,
/// and comes back with its model.
ModelChoice chatModelOf(
  ChatMeta meta,
  AppSettings settings, {
  bool Function(ModelChoice pick)? here,
}) {
  if (meta.provider case final provider?) {
    final own = (
      modelId: meta.model,
      providerId: settings.providerNow(provider),
    );
    if (here?.call(own) ?? true) return own;
    return (
      modelId: settings.defaultModelId,
      providerId: settings.defaultProviderId,
    );
  }
  return (
    modelId: meta.model ?? settings.defaultModelId,
    providerId: meta.model != null ? null : settings.defaultProviderId,
  );
}
