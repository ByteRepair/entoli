import "dart:async";
import "dart:convert";

import "package:collection/collection.dart";
import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";

import "../model/l10n/translation.dart";
import "../model/config.dart";
import "../model/log.dart";
import "../model/agent_backend.dart";
import "../model/agent_definition.dart";
import "../model/agent_browser.dart";
import "../model/trigger_manager.dart" show TriggerRegistryFactory;
import "../model/app_settings.dart";
import "../model/mcp_server_editor.dart";
import "../model/ask.dart";
import "../model/shell_job.dart";
import "../model/chat_log.dart" show replayTree;
import "../model/chat_store.dart";
import "../model/file_tools.dart";
import "../model/llm_provider.dart";
import "../model/model_capability.dart";
import "../model/models.dart";
import "../model/model_registry.dart";
import "../model/provider_usage.dart";
import "../model/permission.dart";
import "../model/project.dart" show defaultProjectDir, homeProject;
import "../model/prompt_library.dart";
import "../model/settings/origin.dart";
import "../model/settings/settings_repo.dart";
import "../model/shell.dart";
import "../model/todo.dart";
import "../model/web_search.dart";
import "../model/media_tools.dart";
import "../store/linked_instructions_store.dart";
import "../store/prompts/prompt_sources.dart" show promptDirsOf;
import "../store/prompts/skill_package.dart";
import "background_jobs.dart";
import "../model/background_report.dart";
import "../model/delegation.dart";
import "builtin_agent.dart";
import "compact_prompt.dart";
import "context_budget.dart";
import "summarizer.dart";
import "memory/instructions.dart";
import "memory/store.dart";
import "llm/gated_client.dart";
import "llm/llm_client.dart";
import "llm/hosted_models.dart";
import "llm/readable_client.dart";
import "llm/llm_registry.dart";
import "llm/providers/provider.dart" show LlmProvider;
import "llm/rate_limit_gate.dart";
import "goal_reviewer.dart";
import "permission_classifier.dart";
import "saved_output.dart";
import "projection.dart";
import "turn_seat.dart";
import "integrations/device_integrations.dart";
import "mcp/mcp_server.dart";
import "mcp/mcp_servers.dart";
import "tools/agent_tool.dart" show AgentCapabilities;
import "tools/bash_tool.dart" show BashTool, runningCommand;
import "builtin_options.dart";

/// The built-in agent, running in this process: the loop is [BuiltinAgent] and
/// this is what Entoli talks to. What the composer's `/` and `@` syntax meant
/// is already on the message it hands over — see "Skills and agents" in
/// `packages/entoli_core/lib/model/skills-and-agents.md`.
class BuiltinBackend implements AgentBackend {
  BuiltinBackend({
    required this.config,
    required this.settingsRepo,
    required this.registry,
    required this.shell,
    required this.webSearch,
    this.mediaTools,
    this.browser = const UnavailableAgentBrowser(),
    this.integrations,
    this.mcp,
    required this.store,
    this.triggerRegistry,
    this.delegation,
    this.editSettings,
    this.editMcp,
    this.options = const BuiltinOptions(),
  }) {
    _running.addListener(_publishActivity);
    _jobs.background.addListener(_publishActivity);
  }

  final AppConfig config;

  /// Where a turn reads its settings: this device's.
  final SettingsRepo settingsRepo;

  final LlmRegistry registry;
  final Shell shell;

  AppSettings get _app => settingsRepo.appAt(SettingsOrigin.here);

  /// Read only here; the pages write through their own.
  late final _linkedInstructions = LinkedInstructionsStore(config);

  /// The chat store, which the agent writes artifacts to; held here because it
  /// resolves which project a chat is in.
  final ChatStore store;

  /// A chat-scoped registry per chat, built where a turn asks for one. Null
  /// where the app runs no trigger manager, and then no turn is offered the
  /// trio.
  final TriggerRegistryFactory? triggerRegistry;

  /// What a turn hands work to — its sub-agents, its sub-sessions, its parent
  /// — built where a turn asks for it. Null where the front end binds none,
  /// and then no turn is offered `task`, `send_message` or `start_session`.
  final DelegationFactory? delegation;

  /// What the customization tools write the app's settings through. Null
  /// withholds them.
  final SettingsEditor? editSettings;

  /// What the MCP tools change the servers through. Null withholds them.
  final McpServerEditor? editMcp;

  /// Entoli's own skills and agents, per project: left for the `task` tool —
  /// which names an `@agent` the user never wrote — and for the skills it
  /// offers the model. Mutable because the Skills page reloads the library, a
  /// running turn keeping what it started with; a project inherits the
  /// default's set and overrides same-named entries.
  final Map<String?, PromptLibrary> _libraries = {};
  void setLibrary(String? project, PromptLibrary library) =>
      _libraries[project] = library;

  /// [project]'s library as a turn under [madeUsingEntoli] reads it, skill
  /// bodies with their attribution blocks resolved as the turn's settings say;
  /// the stored library is kept raw.
  PromptLibrary? libraryFor(String? project, {required bool madeUsingEntoli}) =>
      (_libraries[project] ?? _libraries[null])?.withAttribution(
        credit: madeUsingEntoli,
      );

  PromptLibrary? _turnLibrary(TurnSettings settings) =>
      libraryFor(settings.project, madeUsingEntoli: settings.madeUsingEntoli);

  /// Web search and fetch: `DuckDuckGoSearch`, or a test's fake.
  final WebSearch webSearch;

  /// The bundled PDF, media and image libraries; null where this build has
  /// none, which withholds their tools.
  final MediaPorts? mediaTools;

  /// The browser the `browser_*` tools drive, one tab per chat. Its tools are
  /// offered on a turn where Settings > Agent Browser has picked one.
  final AgentBrowser browser;

  /// The device's integrations and their switches. Null where the device
  /// has none, as in a test.
  final DeviceIntegrations? integrations;

  /// The MCP servers the user added. Null where the front end binds none.
  final McpServers? mcp;

  /// The notes the background memory writes add: the page of the chat they
  /// are about reads its own off the stream.
  final MemoryNotes _memoryNotes = MemoryNotes();

  /// One consolidation at a time: the interval is the real limit, and the
  /// flag is for the turn that finishes while the pass is still mid-call.
  bool _consolidating = false;

  @override
  Stream<MemoryNote> get memoryNotes => _memoryNotes.notes;

  @override
  final SubAgentFeed subAgents = SubAgentFeed();

  /// What each conversation's background work reports to its agent.
  late final ChatInboxes _inboxes = ChatInboxes(store);

  late final BackgroundJobs _jobs = BackgroundJobs(config.fs, _inboxes);

  @override
  ChatShellJobs jobsOf(String chatId) => _jobs.forChat(chatId);

  @override
  ChatInbox inboxOf(ConversationRef conversation) => _inboxes.of(conversation);

  @override
  Future<void> restoreInboxes(String chatId) => _inboxes.restore(chatId);

  /// Limits and timeouts for every turn.
  final BuiltinOptions options;

  @override
  int get subAgentsAtOnce => options.maxConcurrentSubAgents;

  @override
  ValueListenable<Set<String>> get runningTurns => _running;

  @override
  ValueListenable<Map<String, ChatActivity>> get chatActivities => _activities;

  final ValueNotifier<Map<String, ChatActivity>> _activities = ValueNotifier(
    const {},
  );

  /// What each chat waits on or has running, read off the approvals,
  /// questions, background jobs and turns the backend holds.
  void _publishActivity() {
    final waiting = <String>{
      for (final MapEntry(:key, :value) in _approvals.entries)
        if (value.isNotEmpty) key.chatId,
      for (final MapEntry(:key, :value) in _questions.entries)
        if (value.isNotEmpty) key,
    };
    final background = <String, int>{..._jobs.background.value};
    for (final ref in _running.conversations) {
      if (!ref.isChat) {
        background[ref.chatId] = (background[ref.chatId] ?? 0) + 1;
      }
    }
    final next = <String, ChatActivity>{
      for (final id in {...waiting, ...background.keys})
        id: ChatActivity(
          waiting: waiting.contains(id),
          background: background[id] ?? 0,
        ),
    };
    if (mapEquals(next, _activities.value)) return;
    _activities.value = next;
  }

  /// Each conversation's sessions, one per participant who has spoken there.
  final Map<ConversationRef, Map<String, BuiltinSession>> _sessions = {};

  /// The newest usage each chat's model reported, in context tokens — the
  /// fact the auto-compact threshold reads; not a session, but the newest
  /// request's fact.
  final Map<String, int> _usage = {};
  final _RunningTurns _running = _RunningTurns();

  late final _ChatGates _gates = _ChatGates(options);

  /// Every open turn stream per conversation: a parallel round runs several
  /// at once.
  final Map<ConversationRef, Set<StreamController<AgentEvent>>> _controllers =
      {};

  /// Turn streams being stopped, and when each turn has forwarded its last
  /// event — see [abort].
  final Set<StreamController<AgentEvent>> _stopping = {};
  final Map<StreamController<AgentEvent>, Completer<void>> _drained = {};

  @visibleForTesting
  int get openTurnStreams =>
      _controllers.values.fold(0, (n, set) => n + set.length);

  /// By the conversation that asked: a sub-agent's turn ending takes its
  /// own banners and leaves the chat's.
  final Map<ConversationRef, List<ToolApproval>> _approvals = {};

  /// One per approval on screen, completed by whichever comes first: the
  /// user's answer, or the turn ending.
  final Map<String, Completer<ApprovalResponse>> _pending = {};

  /// The same two, for the questions the model puts to the user.
  final Map<String, List<AskRequest>> _questions = {};
  final Map<String, Completer<List<String?>>> _answers = {};

  /// No directories yet: a chat nobody says anything in is never saved, and an
  /// empty `chats/<uuid>/` for each one would outlive it.
  @override
  Future<Chat> createChat({String? title}) async {
    final chatId = const Uuid().v4();
    final now = DateTime.now();
    return Chat(
      state: ChatState(
        id: chatId,
        title: title ?? "New chat",
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  @override
  Stream<AgentEvent> sendPrompt(
    ConversationRef conversation,
    Message prompt, {
    required String participant,
    bool mayDecline = false,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    TurnSettings settings = const TurnSettings(),
    SteerInbox? steers,
  }) => _start(
    conversation,
    prompt,
    participant: participant,
    mayDecline: mayDecline,
    history: history,
    compactions: compactions,
    settings: settings,
    steers: steers,
  );

  @override
  Stream<AgentEvent> resumeTurn(
    ConversationRef conversation, {
    required String participant,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    TurnSettings settings = const TurnSettings(),
    SteerInbox? steers,
  }) => _start(
    conversation,
    null,
    participant: participant,
    history: history,
    compactions: compactions,
    settings: settings,
    steers: steers,
  );

  /// The turn starts when its stream is listened to, so the caller is
  /// listening before it starts (closing a controller nobody listens to never
  /// completes) and a caller stopped before it listened leaves no turn running
  /// behind its back. A resumed turn is never [mayDecline].
  Stream<AgentEvent> _start(
    ConversationRef conversation,
    Message? prompt, {
    required String participant,
    bool mayDecline = false,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    required TurnSettings settings,
    SteerInbox? steers,
  }) {
    final controller = StreamController<AgentEvent>();
    controller.onListen = () {
      (_controllers[conversation] ??= {}).add(controller);
      _drained[controller] = Completer();
      unawaited(
        _runTurn(
          conversation,
          prompt,
          controller,
          participant: participant,
          mayDecline: mayDecline,
          history: history,
          compactions: compactions,
          settings: settings,
          steers: steers,
        ),
      );
    };
    return controller.stream;
  }

  /// [prompt] is the message the user sent, or null to carry on the turn
  /// [history] ends in; everything else either needs is the same.
  Future<void> _runTurn(
    ConversationRef conversation,
    Message? prompt,
    StreamController<AgentEvent> controller, {
    required String participant,
    required bool mayDecline,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    required TurnSettings settings,
    SteerInbox? steers,
  }) async {
    final chatId = conversation.chatId;
    final seat = TurnSeat.of(conversation, maxDepth: _app.subAgentMaxDepth);
    final project = settings.project;
    // One library for the turn, as it stood when the turn began: a reload
    // mid-turn does not reword the turn it is in.
    final library = _turnLibrary(settings);
    // Registered up front and removed by key in the finally: a parallel
    // round runs several turns of one chat, and a chat-keyed map would drop
    // the earlier kill. A signal rather than a kill, so whatever the turn
    // starts hears a stop sent before it existed.
    final stop = Completer<void>();
    final stopKey = _running.add(conversation, () async {
      if (!stop.isCompleted) stop.complete();
    });
    BrowserTab? turnBrowser;
    try {
      // Before the model is resolved, because a `!` turn never needs one: a
      // chat with no provider configured can still run a command.
      if (seat.attended &&
          prompt != null &&
          shellBypassCommand(prompt.plainText) != null) {
        await _runBypass(
          chatId,
          prompt,
          controller,
          stop.future,
          history: history,
          participant: participant,
          project: project,
          sharedWorkspace: settings.sharedWorkspace,
          environment: settings.environment,
          library: library,
        );
        return;
      }

      final target = _resolveModel(settings.model, settings.provider);
      if (target == null) {
        final provider = settings.provider;
        final endpoint = provider == null
            ? null
            : registry.providerFor(provider);
        _fail(
          controller,
          provider == null
              ? "No model is selected. Add a provider in Settings and pick one."
              // Removed from Settings, or never here (a chat mirrored from
              // another device): the id is all that is left to name it by.
              : endpoint == null
              ? missingProviderMessage(englishWords, settings.model, provider)
              : !endpoint.holdsTurns(settings.model)
              ? "${endpoint.config.name}'s model only names chats and checks "
                    "commands: its context is too small for the agent. Pick "
                    "another model for this chat."
              : "${endpoint.config.name} has no default model. Pick a model "
                    "for this chat.",
        );
        return;
      }

      // A turn runs as its participant's file, as the turn's library holds it:
      // the roster only routes to agents the library holds, so a missing file
      // went since the turn was asked for, a member deleted while their turn
      // was queued, or a reply carried on after its agent was deleted. Nobody
      // else can answer as them. A sub-agent was started under a name the
      // library held, or under no file at all.
      final file = library?.find(CompletionKind.agent, participant);
      if (file == null && seat.attended) {
        _fail(
          controller,
          "@$participant no longer exists. Regenerate the reply to have it "
          "answered again.",
        );
        return;
      }

      await config.ensureChatDirs(chatId, project: project);
      await config.ensureProjectDirs(project: project);
      // A chat from before attachments were read-only, or one whose files a
      // restore or a sync wrote, is locked before the agent can reach it.
      await store.lockResources(chatId);
      final readOnly = await _readOnlyFor(chatId, project);
      final workspace = config.workspaceDir(chatId, project: project);
      final projectWorkspace = _projectWorkspaceFor(
        workspace: workspace,
        project: project,
        sharedWorkspace: settings.sharedWorkspace,
      );
      String resolvePath(String path) => resolveWorkspacePath(
        path,
        workspace,
        projectWorkspace,
        guestRoot: shell.guestRoot,
        homePath: shell.homeFor(projectWorkspace),
      );
      // What this turn is offered: the device's facts minus a headless turn's
      // takes and the project's. One value, so the prompt and the tool list
      // cannot disagree.
      final caps = seat.offered(
        AgentCapabilities.forTurn(
          commands: shell.canRunCommands,
          disabled: settings.disabled,
          browser: browser.configured,
          media: mediaTools != null,
        ),
        agent: AgentDefinition.of(file),
      );
      // Read once per turn: a switch flipped or a permission taken back
      // mid-turn reaches the next one.
      final states = caps.integrations
          ? await integrations?.states() ?? const <IntegrationState>[]
          : const <IntegrationState>[];
      final reachable = [
        for (final s in states)
          if (s.live) s.integration,
      ];
      final switchable = [
        for (final s in states)
          if (s.switchable) s.integration.kind,
      ];
      final servers = caps.mcp
          ? mcp?.forTurn(project, attended: seat.attended) ?? const []
          : const <McpServer>[];
      // One gate per chat, shared by its turn and every sub-agent's: bounds
      // in-flight stream() calls and coordinates 429 backoff.
      final rateLimitGate = _gates.hold(chatId);
      final gatedClient = GatedLlmClient(target.client, rateLimitGate);
      // Only to a model the catalog says reasons: another may refuse the field.
      final reasoningEffort = target.info?.reasoning == true
          ? settings.reasoningEffort.wire
          : null;
      final outputLimit = LlmOutputLimit(
        length: settings.responseLength,
        capped: settings.capResponseLength,
        modelLimit: target.info?.output,
      );
      final delegation = this.delegation?.call(
        conversation,
        project: project,
        conversation: [...history, ?prompt],
        compactions: compactions,
        parentChat: settings.parentChat,
        participant: participant,
        omada: settings.omada,
      );
      // Before revival, which runs sub-agents ahead of the agent's own cancel.
      unawaited(stop.future.then((_) => delegation?.cancel()));
      // The AGENTS.md block, loaded once where the two workspace paths are
      // known: a project's own note stands in for the whole block, and where it
      // also asks for the user's instructions the files are read after it so
      // the user's rules win on conflict. A sub-agent's brief is its prompt: it
      // reads no instruction files and keeps no memories.
      final bundled = seat.ifAttended(() => settings.bundledInstructions);
      final readFiles =
          seat.attended &&
          (bundled == null || settings.includesUserInstructions);
      final instructionsF = readFiles
          ? _linkedInstructions.load().then(
              (linked) => loadInstructions(
                config.fs,
                projectWorkspace: projectWorkspace,
                projectFolder: settings.projectFolder,
                global: linked.filesFor(project, config.globalInstructionsFile),
                imports: settings.memory.imports,
                excludes: settings.memory.excludes,
              ),
            )
          : Future.value(const <InstructionFile>[]);
      // The project's memory store, when the subsystem runs at all: the dir is
      // never built twice for a turn, so recall and the agent's tools share
      // one.
      final memoryStore = seat.ifAttended(
        () => switch (settings.memory) {
          MemorySettings(autoMemory: true, :final memoryDir?) => MemoryStore(
            config.fs,
            memoryDir,
          ),
          _ => null,
        },
      );
      // The memories this turn is about, rendered ready to read: the pinned
      // ones in full and the rest as an index. A store that will not answer
      // recalls nothing, the memories being a convenience.
      String recall = "";
      String pinned = "";
      String index = "";
      if (memoryStore != null && settings.memory.recall) {
        try {
          final all = await memoryStore.entries();
          pinned = renderPinned(all);
          index = renderIndex([
            for (final entry in all)
              if (!entry.pinned) entry,
          ]);
          final query =
              (prompt ??
                      history.lastWhereOrNull(
                        (m) => m.role == MessageRole.user,
                      ))
                  ?.plainText ??
              "";
          if (query.isNotEmpty) {
            recall = renderRecall(MemoryStore.recall(query, all));
          }
        } catch (e) {
          logFailure("memory", "recall failed: $e");
        }
      }
      final loaded = await instructionsF;
      // What the conversation has already recorded reading, derived per turn
      // rather than held so a rewind or a re-run keeps the log true; only since
      // the last compaction, whose summary no longer shows the rules — and
      // where the marker cut inside a reply, the parts it left after the cut
      // are still read, so their reads still count.
      final marker = compactions.lastOrNull;
      final cut = marker == null
          ? -1
          : history.indexWhere((m) => m.id == marker.upToMessageId);
      final recorded = [
        for (final (i, m) in history.indexed)
          if (i >= cut)
            for (final part
                in i == cut
                    ? m.parts.skip(marker?.coveredParts ?? m.parts.length)
                    : m.parts)
              if (part is InstructionsPart) ...part.files,
      ];
      final reached = {for (final ref in recorded) ref.path};
      // A nested file stays in the result that pulled it in; the rest are
      // loaded again each turn, so this load's word on them wins.
      final largeInstructions = {
        for (final ref in recorded)
          if (ref.kind == InstructionKind.directory) ref.path: ref,
        for (final file in loaded) file.path: file.ref,
      }.values.where((ref) => ref.isLarge);

      // The read is claimed the moment the load answers: what it claims is what
      // the history does not yet name, and two turns claiming the same new file
      // would both have had to pass this synchronous stretch. Two members'
      // first turns dispatched in parallel can still both label a file new,
      // each deriving from a history that predates the other's reply.
      final fresh = [
        for (final file in loaded)
          if (reached.add(file.path)) file.ref,
      ];
      if (fresh.isNotEmpty) controller.add(InstructionsReadEvent(fresh));
      final instructions = bundled == null
          ? loaded
          : [
              InstructionFile(
                path: homeProject(settings.project) ?? defaultProjectDir,
                kind: InstructionKind.bundled,
                content: bundled,
              ),
              if (settings.includesUserInstructions) ...loaded,
            ];
      // Before the session is built, so the revived results are in the history
      // it is projected from rather than patched in afterwards.
      if (prompt == null && delegation != null) {
        history = await _reviveSubAgents(
          history,
          delegation,
          controller,
          inbox: _inboxes.of(conversation),
          stopped: () => stop.isCompleted,
        );
      }
      final app = _app;
      final window = app.contextWindow(target.info?.context);
      final session = await _sessionOf(
        conversation,
        history,
        rebuild: prompt == null,
        viewer: participant,
        compactions: compactions,
        library: library,
      );
      // A resumed turn has no prompt of its own to read `@agent` mentions out
      // of, or to tell the classifier what was asked, so both come off the
      // message that started it.
      final said =
          prompt ?? history.lastWhereOrNull((m) => m.role == MessageRole.user);
      turnBrowser = caps.browser
          ? (browser.tab(chatId)..downloadDir = p.join(workspace, "downloads"))
          : null;
      if (turnBrowser != null) browser.beginTurn(chatId);
      final agent = BuiltinAgent(
        fs: config.fs,
        asked: Asked.fromLog(history, said),
        session: session,
        viewer: participant,
        agent: AgentDefinition.of(file),
        mayDecline: mayDecline && seat.attended,
        loadResource: _resourcesOf(chatId),
        steers: steers,
        client: gatedClient,
        shell: shell,
        workspace: workspace,
        projectWorkspace: projectWorkspace,
        environment: settings.environment,
        projectFolder: settings.projectFolder,
        model: target.modelId,
        provider: settings.provider,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
        // One attempt per request: the controller retries a failed turn itself,
        // and the two retrying would be the same patience twice. A sub-agent
        // keeps the default patience, a failed worker being a result its parent
        // can redo.
        options: seat.attended
            ? options.copyWith(maxAttempts: 1, stepLimit: settings.turnMaxSteps)
            : options,
        oneShot: seat.oneShot,
        library: library,
        // An Omada room's participants: the library's agents, already
        // tier-walked. Non-null is what says the turn is a room's, even with
        // no library; null — a direct room, Athena alone — keeps the roster
        // tool and `end_turn` off the list.
        roomParticipants: seat.ifAttended(
          () => settings.omada
              ? (library?.entries(CompletionKind.agent) ?? const [])
              : null,
        ),
        // A sub-agent asks as the chat's agent does: its banner is shown in
        // the chat, naming it.
        approveMode: settings.approveMode,
        classifierFor: _resolveClassifier,
        goal: seat.ifAttended(() => settings.goal),
        plan: seat.ifAttended(() => settings.plan),
        goalReviewer: seat.ifAttended(
          () => settings.goal == null
              ? null
              : DeferredGoalReviewer(
                  () async => _goalReviewer(
                    (await settings.policy()).classifier,
                    fallback: LlmGoalReviewer(
                      client: gatedClient,
                      model: target.modelId,
                    ),
                  ),
                ),
        ),
        approve: _awaitApproval,
        answer: seat.attended ? _awaitAnswers : (_) async => const [],
        delegation: delegation,
        inbox: _inboxes.of(conversation),
        webSearch: webSearch,
        mediaTools: mediaTools,
        browser: turnBrowser,
        connectors: [...reachable, ...servers],
        switchable: switchable,
        seesImages: target.images,
        seesPdfs: target.pdfs,
        browserUploads: app.agentBrowserUploads,
        browserApprove: switch (app.agentBrowserApproval) {
          BrowserApproval.never => ApproveMode.never,
          BrowserApproval.classifier => ApproveMode.auto,
          BrowserApproval.always => ApproveMode.ask,
        },
        profile: seat.ifAttended(() => settings.profile),
        tone: settings.tone,
        citations: settings.citations,
        madeUsingEntoli: settings.madeUsingEntoli,
        rateLimitGate: rateLimitGate,
        // Where a bundled note is the whole instruction half, the nested walk
        // on a read — the one memory answer the agent itself consults — is
        // off: there is no file anywhere to pull in.
        memory: readFiles
            ? settings.memory
            : const MemorySettings(nested: false),
        instructions: instructions,
        largeInstructions: largeInstructions,
        context: ContextBudget(
          window: window,
          modelWindow: target.info?.context,
          compactAt: app.compactsAt(window),
        ),
        // Claims what a mid-turn read pulls in against the same set the
        // up-front load spent, so a file reached either way is recorded once.
        claimInstruction: reached.add,
        recall: recall,
        pinned: pinned,
        index: index,
        memoryStore: settings.memory.agentTool ? memoryStore : null,
        memoryChat: settings.memory.agentTool ? chatId : null,
        caps: caps,
        sharedWorkspace: settings.sharedWorkspace,
        policy: settings.policy,
        dataDir: config.dataDir,
        project: project,
        saveArtifact: (path, entryFile, {artifactId}) async {
          final resolved = resolvePath(path);
          if (artifactId != null) {
            await store.updateArtifact(
              chatId,
              artifactId,
              resolved,
              entryFile,
              project: project,
            );
            return artifactId;
          }
          return store.createArtifact(
            chatId,
            resolved,
            entryFile,
            project: project,
          );
        },
        generateImage: _imageGenerator(
          settings.imageProvider,
          settings.imageModel,
          settings.imageQuality,
        ),
        saveResource: (filename, bytes) =>
            store.saveResource(chatId, filename, bytes),
        attachmentsDir: config.resourcesDir(chatId, project: project),
        readOnlyDirs: readOnly,
        registerTrigger: seat.ifAttended(
          () => triggerRegistry?.call(chatId, project),
        ),
        backgroundJobs: seat.ifAttended(
          () => shell.canRunInBackground ? _jobs.forChat(chatId) : null,
        ),
        editSettings: seat.ifAttended(() => editSettings),
        editMcp: seat.ifAttended(() => editMcp),
        packageSkill: (path, name) async {
          final resolved = resolvePath(path);
          final pkg = await packageSkillDirectory(config.fs, resolved, name);
          final bytes = packageSkillBytes(pkg);
          final installId = const Uuid().v4();
          final stagingDir = config.skillStagingDir(
            chatId,
            installId,
            project: project,
          );
          await config.fs.directory(stagingDir).create(recursive: true);
          await config.fs
              .file(p.join(stagingDir, "package.skill"))
              .writeAsBytes(bytes);
          return (installId: installId, name: pkg.name);
        },
        onShellOutput: (callId, text) =>
            controller.add(ShellOutputEvent(callId: callId, text: text)),
        onUsage: seat.ifAttended(
          () =>
              (LlmUsage usage) => _usage[chatId] = usage.contextTokens,
        ),
        summarize: (conversation, {required folds}) => _summarizerFor(
          target,
          chatId,
        ).summarize(conversation, folds: folds),
        userTailTokens: app.userTailTokens,
        toolResultsKept: app.toolResultsKept,
        todosBefore: TodoList.latestIn(history, viewer: participant),
      );
      unawaited(stop.future.then((_) => agent.cancel()));

      final mentions = mentionedAgents(said?.references ?? const []);
      final events = prompt == null
          ? agent.resume(mentions: mentions)
          : agent.run(
              prompt,
              mentions: mentions,
              mayDress: mayDress(session, history, participant),
            );

      var reply = "";
      var endedDone = false;
      await for (final event in events) {
        if (event is TextDelta) reply += event.text;
        if (event is DoneEvent && !event.aborted) {
          // A stopped turn ends aborted, said on the way out.
          if (_stopping.contains(controller)) continue;
          endedDone = true;
        }
        if (event is ApprovalRequestEvent) {
          _approvals.putIfAbsent(conversation, () => []).add(event.approval);
          // Created here rather than where it is awaited: the banner is on
          // screen the moment this is forwarded, so the answer can beat the
          // agent to asking.
          _pending.putIfAbsent(event.approval.id, Completer.new);
          _publishActivity();
        }
        if (event is QuestionRequestEvent) {
          _questions.putIfAbsent(chatId, () => []).add(event.request);
          _answers.putIfAbsent(event.request.id, Completer.new);
          _publishActivity();
        }
        controller.add(event);
      }
      final writer = endedDone && settings.memory.extract
          ? _resolveModel(
              settings.memory.bgModel,
              settings.memory.bgProvider,
              defaultOf: LlmProvider.lightModelOf,
            )
          : null;
      if (memoryStore != null && writer != null) {
        // Unwatched on purpose: the turn is over, and the background memory
        // work must neither slow anything down nor fail. Consolidation rides
        // behind the extraction, the two racing over the store otherwise.
        unawaited(
          _extractMemories(
            target: writer,
            store: memoryStore,
            chatId: chatId,
            prompt: prompt,
            history: history,
            reply: reply,
          ).then(
            (_) => _consolidateMemories(
              target: writer,
              store: memoryStore,
              chatId: chatId,
            ),
          ),
        );
      }
    } catch (e, trace) {
      _fail(controller, "$e", trace: trace);
    } finally {
      if (turnBrowser != null) browser.endTurn(chatId);
      _clearApprovals(conversation);
      _clearQuestions(chatId);
      if (_stopping.remove(controller)) {
        controller.add(const DoneEvent(aborted: true));
      }
      await controller.close();
      _drained.remove(controller)?.complete();
      final open = _controllers[conversation];
      if (open != null && open.remove(controller) && open.isEmpty) {
        _controllers.remove(conversation);
      }
      _gates.release(chatId);
      // Last, after the stream is closed: dropping it here is what releases
      // Android's hold on the process, and the listener is still writing the
      // turn's closing records when the agent itself has stopped.
      _running.removeKey(stopKey);
    }
  }

  /// Where a turn in [project] reaches the project's files and its commands'
  /// `HOME`: the shared workspace where it is shared, the chat's own otherwise,
  /// so nothing reaches past the conversation.
  String _projectWorkspaceFor({
    required String workspace,
    required String? project,
    required bool sharedWorkspace,
  }) => sharedWorkspace
      ? config.projectWorkspaceDir(project: project)
      : workspace;

  /// Run what [prompt] says and be done: no model call, no tools, and no
  /// approval, since the user typed the command rather than being asked to
  /// allow one.
  Future<void> _runBypass(
    String chatId,
    Message prompt,
    StreamController<AgentEvent> controller,
    Future<void> stopped, {
    required List<Message> history,
    required String participant,
    required String? project,
    required bool sharedWorkspace,
    required PromptLibrary? library,
    Map<String, String> environment = const {},
  }) async {
    final command = shellBypassCommand(prompt.plainText)!;
    await config.ensureChatDirs(chatId, project: project);
    final workspace = config.workspaceDir(chatId, project: project);
    final home = _projectWorkspaceFor(
      workspace: workspace,
      project: project,
      sharedWorkspace: sharedWorkspace,
    );
    final run = shell.start(
      command,
      cwd: workspace,
      home: home,
      // The longest a command may be given: the user typed it, is watching
      // it, and stops it when they have seen enough.
      timeout: options.maxCommandTimeout,
      environment: environment,
      project: project,
      // The agent's commands and this share the chat's shell, which
      // respawns where the binds differ.
      readOnly: await _readOnlyFor(chatId, project),
    );
    unawaited(stopped.then((_) => run.kill()));
    controller.add(StatusEvent(runningCommand.english));
    _reportOutput(controller, run);

    // The session does not feed the command and the command does not feed it:
    // a chat reopened after a restart fills its session from the log, and that
    // reading runs while the command takes its time rather than ahead of it.
    final filling = _sessionOf(
      ConversationRef.chat(chatId),
      history,
      viewer: participant,
      library: library,
    );
    final result = await run.result;
    final session = await filling;
    // The directory the shell was left in rides on the part as a fact; the
    // projection words the change, the way it does for the model's commands.
    // So does where a long output was saved, on `bash`'s terms.
    final part = ShellRunPart(
      command: command,
      returnCode: result.returnCode,
      output: result.output,
      exceptionInfo: result.exceptionInfo,
      cwd: result.cwd,
      outputFile: await saveIfLarge(
        config.fs,
        result.output,
        BashTool.outputLimit,
        callId: prompt.id,
        workspace: workspace,
        projectWorkspace: home,
        guestRoot: shell.guestRoot,
      ),
    );
    controller.add(ShellRunEvent(part));
    if (!_stopping.contains(controller)) controller.add(const DoneEvent());
    // The same two functions a turn with a model uses, over the one part just
    // reported: the prompt through `projectionOf`, the reply through
    // `assistantMessages`.
    final dress = mayDress(session, history, participant);
    session.messages
      ..addAll(
        await _projected(
          chatId,
          [prompt],
          first: dress,
          viewer: participant,
          library: library,
          mail: session.mail,
        ),
      )
      ..addAll(assistantMessages([part]));
  }

  /// Whether the turn this dispatch opens may dress its prompt as the task:
  /// the viewer's first own mail, only a user message being mail. An empty
  /// history on a warm session says nothing about the room, so the held words
  /// stand.
  bool mayDress(BuiltinSession session, List<Message> history, String viewer) =>
      (session.isFresh || history.isNotEmpty) &&
      !history.any((m) => isMailTo(m, viewer));

  /// The chat's session for [viewer], filled from [history] where a fill is
  /// due: a first turn fills whole and a resume rebuilds, while **a warm
  /// session runs `_syncSession` first**. [compactions] ride with [history] the
  /// way they ride with the prompt.
  Future<BuiltinSession> _sessionOf(
    ConversationRef conversation,
    List<Message> history, {
    bool rebuild = false,
    required String viewer,
    required PromptLibrary? library,
    List<ConversationCompaction> compactions = const [],
  }) async {
    final chatId = conversation.chatId;
    final session = (_sessions[conversation] ??= {}).putIfAbsent(
      viewer,
      BuiltinSession.new,
    );
    if (rebuild || session.isFresh) {
      await _fill(
        session,
        chatId,
        history,
        viewer: viewer,
        library: library,
        compactions: compactions,
      );
      return session;
    }
    await _syncSession(
      session,
      chatId,
      history,
      compactions: compactions,
      viewer: viewer,
      library: library,
    );
    return session;
  }

  /// The warm session behind [history], which is the thread as the room holds
  /// it now. The session is a cache the log is the truth of: the span the log
  /// gained since the session's covered prefix is worded onto the covered end
  /// and confirmed, so the warm prefix stays a prefix, and what the log no
  /// longer explains is re-worded **from the log itself**, never from the
  /// caller's stale history.
  Future<void> _syncSession(
    BuiltinSession session,
    String chatId,
    List<Message> history, {
    required List<ConversationCompaction> compactions,
    required String viewer,
    required PromptLibrary? library,
  }) async {
    // No history is the caller saying nothing about the room: the held words
    // stand.
    if (history.isEmpty) return;
    final covered = session.covered;
    // A marker whose boundary the covered ids do not hold was taken after this
    // conversation was worded — a compaction inside a running turn, whose
    // reply the warm session only partly holds — so the log is asked again.
    if (compactions.isNotEmpty &&
        !covered.contains(compactions.last.upToMessageId)) {
      return _refillFromLog(session, chatId, viewer: viewer, library: library);
    }
    // The covered ids are the history's head, or the session is beyond what
    // the caller words a room with and the log says it again.
    for (var i = 0; i < covered.length; i++) {
      if (i >= history.length || history[i].id != covered[i]) {
        return _refillFromLog(
          session,
          chatId,
          viewer: viewer,
          library: library,
        );
      }
    }
    final gained = history.sublist(covered.length);
    if (gained.isEmpty) return;

    // The dress, per message, is a fact of the room: the viewer's first own
    // mail dresses and nothing after it does; [ownBefore] carries through the
    // walk.
    var ownBefore = history
        .take(covered.length)
        .any((m) => isMailTo(m, viewer));

    final tail = session.tail;
    // The live tail beyond the covered prefix is the last turns' own wording:
    // each gained message is confirmed against the tail's next slice, and the
    // rest words as one span. A first disagreement sends the whole thing to
    // the log.
    var confirmed = 0;
    final confirmedIds = <String>[];
    final fresh = <Message>[];
    for (final (index, message) in gained.indexed) {
      if (confirmed < tail.length) {
        final mine = isMailTo(message, viewer);
        final entries = await _projected(
          chatId,
          [message],
          first: mine && !ownBefore,
          viewer: viewer,
          library: library,
        );
        if (_sameSlice(tail, confirmed, entries)) {
          confirmed += entries.length;
          confirmedIds.add(message.id);
          ownBefore = ownBefore || mine;
          continue;
        }
        return _refillFromLog(
          session,
          chatId,
          viewer: viewer,
          library: library,
        );
      }
      // Past the tail: the whole span from here words as it stands, first
      // own-mail inside and all.
      fresh.addAll(gained.sublist(index));
      break;
    }
    if (fresh.isNotEmpty) {
      final wordings = await _projected(
        chatId,
        fresh,
        first: !ownBefore,
        viewer: viewer,
        library: library,
        mail: session.mail,
      );
      session.messages.addAll(wordings);
      confirmedIds.addAll([for (final message in fresh) message.id]);
      confirmed += wordings.length;
    }
    session.advance(confirmed, confirmedIds);
  }

  /// Fill [session] whole from the log, the room's one source of truth; a log
  /// that says nothing leaves the session as it stands.
  Future<void> _refillFromLog(
    BuiltinSession session,
    String chatId, {
    required String viewer,
    required PromptLibrary? library,
  }) async {
    final replayed = replayTree(await store.readRecords(chatId));
    if (replayed.messages.isEmpty) return;
    await _fill(
      session,
      chatId,
      replayed.messages,
      viewer: viewer,
      library: library,
      compactions: replayed.compactions,
    );
  }

  /// Word [messages] onto [session] whole: the conversation a marker left, and
  /// the viewer's own messages among it that a compaction inside a turn keeps
  /// word for word. The one place a whole re-projection lands, so neither list
  /// can be put back without the other.
  Future<void> _fill(
    BuiltinSession session,
    String chatId,
    List<Message> messages, {
    required String viewer,
    required PromptLibrary? library,
    List<ConversationCompaction> compactions = const [],
  }) async {
    final mail = <LlmMessage>[];
    session.replaceWith(
      await _projected(
        chatId,
        messages,
        viewer: viewer,
        compactions: compactions,
        library: library,
        mail: mail,
      ),
      mail: mail,
    );
    session.coveredBy(messages);
    session.opensWithSummary =
        verbatimFrom(messages, compactions).marker != null;
  }

  /// Byte-for-byte the same conversation entry: two independently built
  /// wordings of the same records must compare equal, or the sync's confirm
  /// refuses every entry that carries a call.
  static bool _sameWording(LlmMessage a, LlmMessage b) =>
      a.role == b.role &&
      a.text == b.text &&
      a.reasoning == b.reasoning &&
      a.reasoningSignature == b.reasoningSignature &&
      a.toolCallId == b.toolCallId &&
      const ListEquality<LlmToolCall>().equals(a.toolCalls, b.toolCalls) &&
      const ListEquality<LlmAttachment>().equals(a.attachments, b.attachments);

  /// Whether [entries] word exactly what [tail] holds from [at] on.
  static bool _sameSlice(
    List<LlmMessage> tail,
    int at,
    List<LlmMessage> entries,
  ) {
    if (at + entries.length > tail.length) return false;
    for (var i = 0; i < entries.length; i++) {
      if (!_sameWording(tail[at + i], entries[i])) return false;
    }
    return true;
  }

  /// The user's own `!` command, watched through the agent's one watch shape —
  /// no call id, there being nothing called a tool.
  void _reportOutput(StreamController<AgentEvent> controller, ShellRun run) =>
      watchShellOutput(run.output, run.result, (text) {
        if (!controller.isClosed) {
          controller.add(ShellOutputEvent(callId: null, text: text));
        }
      });

  /// Where this chat's attachment bytes come from, for the projection.
  ResourceLoader _resourcesOf(String chatId) =>
      (resource) => store.readResource(chatId, resource);

  /// What a command in this chat must not write: its own attachments and every
  /// prompt directory its project reads ([promptDirsOf]), one list for every
  /// shell so proot and iSH guard the same places. Only those that exist, proot
  /// refusing a bind whose host path is missing.
  Future<List<String>> _readOnlyFor(String chatId, String? project) async {
    final dirs = [
      config.resourcesDir(chatId, project: project),
      for (final dir in promptDirsOf(
        config,
        project: project,
        settings: settingsRepo,
      ))
        dir.path,
    ];
    return [
      for (final dir in dirs)
        if (config.fs.directory(dir).existsSync()) dir,
    ];
  }

  /// [messages] of this chat as the model reads them, the attachments read and
  /// named from its own `resources/`: the one way the backend projects.
  ///
  /// The recent-messages budget is read here rather than handed in, so a call
  /// that forgets to pass it cannot word the same summary differently from the
  /// one that took it. A span with no marker keeps nothing, so it is not asked.
  Future<List<LlmMessage>> _projected(
    String chatId,
    List<Message> messages, {
    bool first = true,
    required String viewer,
    required PromptLibrary? library,
    List<ConversationCompaction> compactions = const [],
    List<LlmMessage>? mail,
  }) async {
    final project = await store.projectOf(chatId);
    return projectionOf(
      messages,
      first: first,
      viewer: viewer,
      compactions: compactions,
      load: _resourcesOf(chatId),
      resourcesDir: config.resourcesDir(chatId, project: project),
      library: library,
      userTailTokens: compactions.isEmpty ? 0 : _app.userTailTokens,
      mail: mail,
    );
  }

  /// Carry on the sub-agents the interrupted turn left in flight: a `task` or
  /// `send_message` call whose result never landed is answered by reviving the
  /// sub-agent that was answering it. Nothing asks the user or the model, a
  /// sub-agent being machinery inside a turn they already said to continue; a
  /// call whose sub-agent never wrote an answer is left alone.
  Future<List<Message>> _reviveSubAgents(
    List<Message> history,
    Delegation delegation,
    StreamController<AgentEvent> controller, {
    required ChatInbox inbox,
    required bool Function() stopped,
  }) async {
    final reply = history.lastOrNull;
    if (reply == null || reply.role != MessageRole.assistant) return history;

    final answered = reply.parts
        .whereType<ToolResultPart>()
        .map((p) => p.result.callId)
        .toSet();
    final pending = <String, String>{
      for (final part in reply.parts.whereType<ToolCallPart>())
        if (!answered.contains(part.toolCall.id))
          part.toolCall.id: ?waitsOn(part.toolCall),
    };
    if (pending.isEmpty) return history;

    final revived = await Future.wait(
      pending.entries.map((call) async {
        final result = await delegation.resume(call.value, callId: call.key);
        return result == null
            ? null
            : ToolResult(
                callId: call.key,
                returnCode: result.returnCode,
                output: result.output,
                exceptionInfo: result.exceptionInfo,
              );
      }),
    );

    final results = revived.nonNulls.toList();
    if (results.isEmpty) return history;
    // A result after the stop may not be kept: the notes wait for a turn.
    final notes = stopped() ? const <String>[] : inbox.takeNotes();
    if (notes.isNotEmpty) {
      final last = results.removeLast();
      results.add(last.copyWith(notes: [...last.notes, ...notes]));
    }
    // Through the event stream like any other result, so the reply on screen
    // and the records in `conv.jsonl` both gain it without a second path.
    for (final result in results) {
      controller.add(ToolResultEvent(result));
    }
    return [
      ...history.take(history.length - 1),
      reply.copyWith(
        parts: [
          ...reply.parts,
          for (final result in results) MessagePart.toolResult(result: result),
        ],
      ),
    ];
  }

  void _fail(
    StreamController<AgentEvent> controller,
    String message, {
    StackTrace? trace,
  }) {
    controller.add(ErrorEvent(message, trace: trace?.toString()));
    controller.add(const DoneEvent());
  }

  /// Asked outside every chat's session, so this is never part of the
  /// conversation the agent is holding. The timeout is on the stream rather
  /// than the future it collects, a timed-out future leaving the response read
  /// to nobody.
  @override
  Future<String?> ask(
    String prompt, {
    required String? model,
    required String? provider,
  }) async {
    final target = _resolveModel(
      model,
      provider,
      defaultOf: LlmProvider.lightModelOf,
      shortAsk: true,
    );
    if (target == null) return null;
    try {
      final answer = await _oneCompletion(target, [
        LlmMessage(role: LlmRole.user, text: prompt),
      ], timeout: const Duration(seconds: 60));
      return answer == null || answer.isEmpty ? null : answer;
    } catch (_) {
      return null;
    }
  }

  /// The summarizer: the conversation as any turn would read it, one ask, one
  /// reply, on the chat's own model — the summary is only as good as the
  /// context it had. The window is minutes rather than [ask]'s sixty: a long
  /// conversation is a long read. A failure is [NotCompacted] with the reason,
  /// said in the log too, since the chat draws it and a log is what gets sent.
  @override
  Future<CompactOutcome> compact(
    ConversationRef conversation, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    required TurnSettings settings,
    required String? instructions,
    required String viewer,
  }) async {
    final chatId = conversation.chatId;
    NotCompacted fail(String reason) {
      logFailure("compact", "$chatId: $reason");
      return NotCompacted(reason);
    }

    if (_running.any(conversation)) {
      return fail("A turn is running in this chat, so it was not compacted.");
    }
    final target = _resolveModel(settings.model, settings.provider);
    if (target == null) {
      return fail("No model is set up to summarize this chat with.");
    }
    final library = _turnLibrary(settings);
    // Summarized as Athena reads the room: the default route's view, in
    // which the room's says to nobody else are her own.
    final projected = await _projected(
      chatId,
      history,
      viewer: viewer,
      compactions: compactions,
      library: library,
    );
    final summary = await _summarizerFor(target, chatId).summarize(
      projected,
      instructions: instructions,
      folds: verbatimFrom(history, compactions).marker != null,
    );
    switch (summary) {
      case SummaryFailed(:final reason):
        return fail(reason);
      case Summarized(:final text):
        final marker = ConversationCompaction(
          upToMessageId: history.last.id,
          summary: text,
        );
        final after = await _projected(
          chatId,
          history,
          viewer: viewer,
          compactions: [...compactions, marker],
          library: library,
        );
        final keep = _app.toolResultsKept;
        return Compacted(
          marker.copyWith(
            chatTokens: estimateTokens(ToolResultElision.applyTo(after, keep)),
          ),
        );
    }
  }

  /// Who summarizes [chatId]'s conversations: one ask or more on [target]'s
  /// model, whose own window is the budget where the registry knows it and the
  /// settings' global guess otherwise. The same one `/compact` and a running
  /// turn ask.
  ConversationSummarizer _summarizerFor(_Target target, String chatId) =>
      ConversationSummarizer(
        complete: (messages, {required timeout}) =>
            _oneCompletion(target, messages, timeout: timeout),
        window: target.info?.context ?? _app.totalContext,
        chatId: chatId,
      );

  /// What a turn that ended cleanly leaves behind: a background model reads
  /// the exchange and keeps the facts that outlive it. Runs unwatched, so it
  /// fails by writing nothing and leaving a line in the log.
  Future<void> _extractMemories({
    required _Target target,
    required MemoryStore store,
    required String chatId,
    required Message? prompt,
    required List<Message> history,
    required String reply,
  }) async {
    final said =
        (prompt ?? history.lastWhereOrNull((m) => m.role == MessageRole.user))
            ?.plainText ??
        "";
    final replyText = reply.trim();
    if (said.trim().isEmpty && replyText.isEmpty) return;
    // What is already kept, the newest first, with the ids that are the handles
    // for the replaces and delete keys. A store that will not answer is no
    // better than an empty one.
    String existing = "";
    try {
      existing = renderRecall(
        [...(await store.entries())].reversed.toList(),
        withIds: true,
      );
    } catch (e) {
      logFailure("memory", "could not read the store for extraction: $e");
    }
    final question =
        "Here is an exchange between a user and an assistant:\n\n"
        "User: $said\n\n"
        "Assistant: $replyText\n\n"
        "${existing.isEmpty ? "" : "Memories already kept about this project:\n$existing\n\n"}"
        "Decide whether this exchange holds anything worth knowing in a "
        "later, unrelated conversation. Most exchanges hold nothing, and then "
        "every key is empty. Keep only what will still be true months from "
        "now: a preference or way of working the user stated, a lasting fact "
        "about the user, or a constraint or decision about a project that its "
        "files and history would not show. Never keep the progress of the task "
        "at hand — what was done, built, tested, committed, pushed, merged or "
        "planned, a branch, commit, pull request or file name, a test result; "
        "never what the code, a file or a repository's history already says; "
        "never news, prices or other facts about the world that will date; "
        "never something the user only mentioned in passing; never secrets, "
        "keys or credentials. Never repeat a memory that is already kept: "
        "leave it alone, or correct it through replaces. One fact per entry, "
        "each in one or two sentences, written so it makes sense without this "
        "exchange. Reply with JSON only: {\"memories\": [\"...\"], "
        "\"replaces\": {\"<id>\": \"...\"}, \"delete\": [\"<id>\"]}, where "
        "memories is a new fact, replaces corrects one of the ones above by "
        "its id, and delete spends one the exchange contradicts or supersedes.";
    try {
      final answer =
          await _oneCompletion(target, [
            LlmMessage(role: LlmRole.user, text: question),
          ], timeout: const Duration(seconds: 60)) ??
          "";
      final ops = _maintainFrom(answer);
      if (ops.add.isEmpty && ops.replaces.isEmpty && ops.delete.isEmpty) return;
      final result = await store.maintain(
        delete: ops.delete,
        replaces: ops.replaces,
        add: ops.add,
        chat: chatId,
      );
      if (result.added > 0) {
        _memoryNotes.add(MemoryNote(chatId, result.added));
      }
    } catch (e) {
      logFailure("memory", "extraction failed: $e");
    }
  }

  /// The slow half of the memory's housekeeping: consolidation tidies what
  /// extraction has grown — duplicates and superseded entries. It rides
  /// extraction's gate and earns its model call with a threshold, a store grown
  /// past [consolidationMinEntries] and at most one pass per
  /// [consolidationMinInterval].
  Future<void> _consolidateMemories({
    required _Target target,
    required MemoryStore store,
    required String chatId,
  }) async {
    if (_consolidating) return;
    _consolidating = true;
    try {
      final all = await store.entries();
      // Pinned memories are the user's standing orders rather than store
      // growth: the pass neither sees them nor may spend them.
      final offered = [
        for (final entry in all)
          if (!entry.pinned) entry,
      ];
      if (offered.length < consolidationMinEntries) return;
      final now = DateTime.now();
      final last = await store.lastConsolidated();
      if (last != null && now.difference(last) < consolidationMinInterval) {
        return;
      }
      final question =
          "Memories kept about this project:\n"
          "${renderConsolidation(offered)}\n\n"
          "Tidy these memories. Merge two entries that say the same thing by "
          "rewriting one with the merged wording and spending the other; spend "
          "an entry that is plainly superseded or contradicted by a newer one; "
          "spend an entry that only records the progress of a task — what was "
          "done, committed, pushed, merged or tested, a branch or pull request "
          "— since that is over by the time it is read; and leave everything "
          "else exactly as it is. Only what is listed decides: never delete or "
          "change an entry on a guess, and where two entries could be read "
          "either way, keep both. Reply with JSON only: {\"memories\": [...], "
          "\"replaces\": {\"<id>\": \"...\"}, \"delete\": [\"<id>\"]}, where "
          "replaces rewrites an entry by its id, delete spends one, and "
          "memories is empty unless the merge leaves behind a fact none of the "
          "entries held; never list an entry above in it again. If nothing is "
          "wrong, all three empty.";
      try {
        final answer =
            await _oneCompletion(target, [
              LlmMessage(role: LlmRole.user, text: question),
            ], timeout: const Duration(seconds: 60)) ??
            "";
        final ops = _maintainFrom(answer);
        if (ops.add.isNotEmpty ||
            ops.replaces.isNotEmpty ||
            ops.delete.isNotEmpty) {
          final pinned = {
            for (final entry in all)
              if (entry.pinned) entry.id,
          };
          await store.maintain(
            delete: [
              for (final id in ops.delete)
                if (!pinned.contains(id)) id,
            ],
            replaces: {
              for (final e in ops.replaces.entries)
                if (!pinned.contains(e.key)) e.key: e.value,
            },
            add: ops.add,
            chat: chatId,
          );
        }
        // The interval is owed whatever the pass found: an hour with nothing
        // to tidy is an hour of not asking again.
        await store.stampConsolidated(now);
      } catch (e) {
        logFailure("memory", "consolidation failed: $e");
      }
    } finally {
      _consolidating = false;
    }
  }

  /// The one-shot read on [target]'s model; see [OneCompletion.complete].
  Future<String?> _oneCompletion(
    _Target target,
    List<LlmMessage> messages, {
    required Duration timeout,
  }) =>
      target.client.complete(messages, model: target.modelId, timeout: timeout);

  /// The maintenance JSON, read as liberally as the model writes it: the old
  /// shape — an array of strings, or an object holding one — reads as new
  /// facts, and the object adds the replaces and delete keys.
  ({List<String> add, Map<String, String> replaces, List<String> delete})
  _maintainFrom(String answer) {
    const empty = (
      add: <String>[],
      replaces: <String, String>{},
      delete: <String>[],
    );
    Object? decoded;
    try {
      decoded = jsonDecode(answer.trim());
    } catch (_) {
      final fenced = RegExp(r"```(?:json)?\n([\s\S]*?)```").firstMatch(answer);
      if (fenced == null) return empty;
      try {
        decoded = jsonDecode(fenced.group(1)!.trim());
      } catch (_) {
        return empty;
      }
    }
    if (decoded is List) {
      return (add: _factsFrom(decoded), replaces: const {}, delete: const []);
    }
    if (decoded is! Map) return empty;
    final replaces = <String, String>{};
    final rawReplaces = decoded["replaces"];
    if (rawReplaces is Map) {
      for (final entry in rawReplaces.entries) {
        final key = entry.key;
        final text = entry.value is String
            ? _fact(entry.value as String)
            : null;
        if (key is! String || text == null) continue;
        replaces[key] = text;
      }
    }
    final memories = decoded["memories"] ?? decoded["add"];
    return (
      add: memories is List ? _factsFrom(memories) : const [],
      replaces: replaces,
      delete: [
        if (decoded["delete"] case final List delete)
          for (final entry in delete)
            if (entry is String) entry,
      ],
    );
  }

  /// One fact as the store takes it: trimmed and cut to the write cap, or
  /// nothing where there is no fact at all.
  String? _fact(String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    return text.length > recallEntryChars
        ? text.substring(0, recallEntryChars)
        : text;
  }

  /// The new-fact half of the answer, at most five of them, the way the old
  /// shape was.
  List<String> _factsFrom(Object? value) {
    final facts = <String>[];
    for (final entry in (value as List)) {
      final text = entry is String ? _fact(entry) : null;
      if (text == null) continue;
      facts.add(text);
      if (facts.length == 5) break;
    }
    return facts;
  }

  /// The config is read once and reused, since going back through the registry
  /// by id would re-read `settings.json` for each question.
  ///
  /// [defaultOf] says which provider field a null model resolves to; None is
  /// None, a provider without that field leaving nothing to answer with, not a
  /// guess from a model list. [shortAsk] is a title's or a verdict's ask, which
  /// a model too small for turns answers ([ModelInfo.holdsTurns]); everything
  /// else resolves one to nothing, so a setting naming one leaves its feature
  /// off rather than compacting on every turn.
  _Target? _resolveModel(
    String? model,
    String? provider, {
    String? Function(LlmProvider) defaultOf = LlmProvider.chatModelOf,
    bool shortAsk = false,
  }) {
    if (provider == null) return null;
    final endpoint = registry.providerFor(provider);
    if (endpoint == null) return null;
    final modelId = model ?? defaultOf(endpoint);
    if (modelId == null || modelId.isEmpty) return null;
    if (!shortAsk && !endpoint.holdsTurns(modelId)) return null;
    final client = registry.clientOf(endpoint);
    final info = endpoint.modelInfo(modelId);
    // Here rather than at each request: everything that asks the model
    // resolves it through this. Unknown passes images through; not PDFs, which
    // most endpoints refuse outright whatever the model.
    final images = info?.readsImages ?? true;
    final pdfs = (info?.readsPdfs ?? false) && endpoint.takesPdfs;
    return (
      client: endpoint.naming(
        ReadableClient(client, images: images, pdfs: pdfs),
      ),
      modelId: modelId,
      info: info,
      images: images,
      pdfs: pdfs,
    );
  }

  /// The classifier model, resolved the same way the main model is; null when
  /// no classifier provider is named.
  _Target? _classifierTarget(ModelChoice choice) => _resolveModel(
    choice.modelId,
    choice.providerId,
    defaultOf: LlmProvider.lightModelOf,
    shortAsk: true,
  );

  /// The permission classifier on the classifier model; null, and auto mode
  /// falls back to asking, where none is named.
  PermissionClassifier? _resolveClassifier(ModelChoice choice) {
    final target = _classifierTarget(choice);
    if (target == null) return null;
    return LlmClassifier(
      client: target.client,
      model: target.modelId,
      context: target.info?.context,
    );
  }

  /// Who reviews a goal at a stop: the classifier model where one is named, as
  /// Claude Code does, else [fallback], the turn's own model, as OpenCode does.
  /// A classifier model too small for turns ([ModelInfo.holdsTurns]) falls
  /// back too, since a digest of the conversation is no short ask.
  GoalReviewer _goalReviewer(
    ModelChoice choice, {
    required GoalReviewer fallback,
  }) {
    final target = _resolveModel(
      choice.modelId,
      choice.providerId,
      defaultOf: LlmProvider.lightModelOf,
    );
    if (target == null) return fallback;
    return LlmGoalReviewer(client: target.client, model: target.modelId);
  }

  /// Null, and so no tool, where the image model is off or its provider makes
  /// no images.
  ImageGenerator? _imageGenerator(
    String? provider,
    String? model,
    ImageQuality quality,
  ) {
    final endpoint = provider == null ? null : registry.providerFor(provider);
    final modelId = model ?? endpoint?.imageModel;
    if (endpoint == null || modelId == null) return null;
    return registry
        .resolve<ImageModel>((providerId: endpoint.id, modelId: modelId))
        ?.generator(
          quality: quality == ImageQuality.auto ? null : quality.name,
        );
  }

  Future<ApprovalResponse> _awaitApproval(ToolApproval approval) =>
      _pending.putIfAbsent(approval.id, Completer.new).future;

  Future<List<String?>> _awaitAnswers(AskRequest request) =>
      _answers.putIfAbsent(request.id, Completer.new).future;

  /// A turn that ended with a question still on screen would leave the banner
  /// there and the next answer with nothing to answer.
  void _clearApprovals(ConversationRef conversation) {
    final cleared = _approvals.remove(conversation);
    if (cleared == null) return;
    for (final approval in cleared) {
      final completer = _pending.remove(approval.id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(ApprovalResponse.deny);
      }
    }
    _publishActivity();
  }

  /// Likewise for the panel: an abandoned turn answers its own questions with
  /// nothing rather than leaving the agent waiting on a screen that has gone.
  void _clearQuestions(String chatId) {
    final cleared = _questions.remove(chatId);
    if (cleared == null) return;
    for (final request in cleared) {
      final completer = _answers.remove(request.id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(request.unanswered);
      }
    }
    _publishActivity();
  }

  /// What is on screen for [chatId], for tests of this class: a copy, since
  /// answering one removes it.
  @visibleForTesting
  Future<List<ToolApproval>> pendingApprovals(String chatId) async =>
      List.unmodifiable([
        for (final MapEntry(:key, :value) in _approvals.entries)
          if (key.chatId == chatId) ...value,
      ]);

  @visibleForTesting
  List<AskRequest> pendingQuestions(String chatId) =>
      List.unmodifiable(_questions[chatId] ?? const []);

  @override
  Future<void> respondApproval(
    String chatId,
    String approvalId,
    ApprovalResponse response,
  ) async {
    for (final MapEntry(:key, :value) in _approvals.entries) {
      if (key.chatId == chatId) value.removeWhere((a) => a.id == approvalId);
    }
    // Completed in place rather than removed: the agent may not have got round
    // to awaiting it yet, and has to find this answer rather than a fresh
    // completer nobody will complete. `_clearApprovals` does the removing.
    final completer = _pending[approvalId];
    if (completer != null && !completer.isCompleted) {
      completer.complete(response);
    }
    _publishActivity();
  }

  @override
  Future<void> respondQuestions(
    String chatId,
    String requestId,
    List<String?> answers,
  ) async {
    _questions[chatId]?.removeWhere((r) => r.id == requestId);
    final completer = _answers[requestId];
    if (completer != null && !completer.isCompleted) {
      completer.complete(answers);
    }
    _publishActivity();
  }

  @override
  Future<void> abort(ConversationRef conversation) async {
    final open = Set.of(
      _controllers[conversation] ?? const <StreamController<AgentEvent>>{},
    );
    _stopping.addAll(open);
    // Every turn the conversation has in flight, not the last one registered.
    await _running.stopAll(conversation);
    _clearApprovals(conversation);
    if (conversation.isChat) _clearQuestions(conversation.chatId);
    // Waited out, never timed out: a killed command's result arrives after
    // the kill, and a turn given up on keeps writing to the chat's session
    // after the next turn has taken it.
    await Future.wait([
      for (final controller in open)
        if (_drained[controller] case final drained?) drained.future,
    ]);
  }

  @override
  Future<void> abortChat(String chatId) =>
      Future.wait(_running.of(chatId).map(abort));

  @override
  Future<void> resetSession(ConversationRef conversation) async {
    await _running.stopAll(conversation);
    _sessions.remove(conversation);
  }

  @override
  Future<void> disposeChat(String chatId) async {
    // Before the store forgets it: which project the chat's shell stood in.
    final project = await store.projectOf(chatId);
    shell.closeSession(config.workspaceDir(chatId, project: project));
    // First: what the abort below cuts off reports to a chat that is gone.
    await _inboxes.closeChat(chatId);
    await abortChat(chatId);
    await _jobs.closeChat(chatId);
    await browser.closeTab(chatId);
    _sessions.removeWhere((ref, _) => ref.chatId == chatId);
    _usage.remove(chatId);
  }

  @override
  int? usageFor(String chatId) => _usage[chatId];

  @override
  int? contextWindowOf(ModelChoice choice) {
    final provider = choice.providerId;
    final endpoint = provider == null ? null : registry.providerFor(provider);
    if (endpoint == null) return null;
    return endpoint.modelInfo(choice.modelId ?? endpoint.chatModel)?.context;
  }

  @override
  Future<List<ProviderUsage>> providerUsage(String providerId) async {
    final provider = registry.providerFor(providerId);
    return provider == null ? const [] : registry.usageOf(provider);
  }

  @override
  void closeChatShell(String chatId, {required String? project}) =>
      shell.closeSession(config.workspaceDir(chatId, project: project));

  /// Concurrently: this runs on the way out, and the app would otherwise wait
  /// out every live turn's process kill one after another.
  @override
  Future<void> shutdown() async {
    await Future.wait(_running.conversations.map(abort));
    await _jobs.close();
    await _inboxes.close();
    _sessions.clear();
    registry.close();
    webSearch.close();
    await browser.close(why: "The app quit.");
    await _memoryNotes.close();
    await subAgents.close();
  }

  @override
  Future<List<ModelOption>> models() => registry.models();

  @override
  T? resolveModel<T extends Model>(ModelRef ref) => registry.resolve<T>(ref);
}

/// The turns in flight, and which chats they belong to as that changes: one
/// object rather than a map beside a notifier, since two structures kept in
/// step by hand are one forgotten update away from a foreground service that
/// never goes away.
class _RunningTurns extends ValueNotifier<Set<String>> {
  _RunningTurns() : super(const {});

  /// How to stop each: an agent's own `cancel` for a model-driven turn, the
  /// command's `kill` for a `!` one. Keyed by conversation **and a token**,
  /// since a parallel round runs several turns of one conversation at once.
  final Map<(ConversationRef, int), Future<void> Function()> _turns = {};

  var _token = 0;

  /// Registers a stop for [conversation], returning the key the turn's own
  /// cleanup removes.
  (ConversationRef, int) add(
    ConversationRef conversation,
    Future<void> Function() stop,
  ) {
    final key = (conversation, _token++);
    _turns[key] = stop;
    value = chats;
    return key;
  }

  /// The turn [key] registered finished on its own. Publishes only where
  /// something was actually removed — a `Set` compares by identity, so a
  /// fresh one would notify every time.
  void removeKey((ConversationRef, int) key) {
    if (_turns.remove(key) != null) value = chats;
  }

  /// The chats with a turn in flight — what [runningTurns] publishes.
  Set<String> get chats => {for (final (ref, _) in _turns.keys) ref.chatId};

  Set<ConversationRef> get conversations => {
    for (final (ref, _) in _turns.keys) ref,
  };

  /// [chatId]'s conversations with a turn in flight, its sub-agents' too.
  Set<ConversationRef> of(String chatId) => {
    for (final ref in conversations)
      if (ref.chatId == chatId) ref,
  };

  Iterable<(ConversationRef, int)> _keysOf(ConversationRef conversation) =>
      _turns.keys.where((k) => k.$1 == conversation);

  /// Whether [conversation] holds a turn in flight — the guard a background
  /// call checks, since the session it would summarize is being rewritten
  /// underneath it.
  bool any(ConversationRef conversation) => _keysOf(conversation).isNotEmpty;

  /// Kills every stop [conversation] holds, in the order they were registered.
  Future<void> stopAll(ConversationRef conversation) async {
    final keys = _keysOf(conversation).toList();
    for (final key in keys) {
      await _turns.remove(key)?.call();
    }
    if (keys.isNotEmpty) value = chats;
  }
}

/// One [RateLimitGate] per chat while any of its turns run, so a chat's turn
/// and its sub-agents' bound their requests and back off from a 429 as one.
class _ChatGates {
  _ChatGates(this._options);

  final BuiltinOptions _options;
  final _gates = <String, ({RateLimitGate gate, int holders})>{};

  RateLimitGate hold(String chatId) {
    final held = _gates[chatId];
    final gate =
        held?.gate ??
        RateLimitGate(
          maxConcurrent: _options.maxConcurrentLlmRequests,
          maxRetryBudget: _options.rateLimitRetryBudget,
        );
    _gates[chatId] = (gate: gate, holders: (held?.holders ?? 0) + 1);
    return gate;
  }

  void release(String chatId) {
    final held = _gates[chatId];
    if (held == null) return;
    if (held.holders <= 1) {
      _gates.remove(chatId);
    } else {
      _gates[chatId] = (gate: held.gate, holders: held.holders - 1);
    }
  }
}

/// A model resolved to ask: the client, the id, and what the catalog knows.
typedef _Target = ({
  LlmClient client,
  String modelId,
  ModelInfo? info,
  bool images,
  bool pdfs,
});
