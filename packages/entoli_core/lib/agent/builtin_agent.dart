import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:flutter/foundation.dart" show visibleForTesting;
import "package:file/file.dart";
import "package:uuid/uuid.dart";

import "../model/l10n/translation.dart";
import "../model/agent_backend.dart";
import "../model/agent_definition.dart";
import "../model/agent_browser.dart";
import "../model/ask.dart";
import "../model/file_tools.dart";
import "../model/formatting.dart" show tokenCount;
import "../model/goal.dart";
import "../model/log.dart" show logFailure;
import "../model/todo.dart";
import "../model/models.dart";
import "../model/permission.dart";
import "../model/plan.dart"
    show PlanReader, PlanState, planDoneToolName, writesPlan;
import "../model/profile.dart";
import "../model/project_folder.dart";
import "../model/prompt_library.dart";
import "../model/shell.dart";
import "../model/system_notification.dart";
import "../model/tone.dart";
import "../model/turn_action.dart";
import "../model/work_folders.dart" show grantsNow;
import "../model/trigger_manager.dart" show TriggerRegistry;
import "../model/turn_recorder.dart";
import "../model/web_search.dart";
import "../model/app_settings.dart";
import "../model/mcp_server_editor.dart";
import "../model/media_tools.dart";
import "approval_gate.dart";
import "background_jobs.dart";
import "../model/background_report.dart" show ChatInbox;
import "../model/delegation.dart";
import "compact_prompt.dart" show charsPerToken, estimateTokens;
import "context_budget.dart";
import "saved_output.dart";
import "summarizer.dart";
import "goal_reviewer.dart";
import "llm/llm_client.dart";
import "llm/rate_limit_gate.dart";
import "memory/instructions.dart";
import "memory/store.dart";
import "projection.dart";
import "templates.dart";
import "integrations/integration.dart";
import "tools/agent_tool.dart";
import "tools/grant_nudge.dart";
import "tools/plan_tools.dart" show PlanStop, readPlanForStop;
import "tools/registry.dart";
import "tools/tool_scopes.dart";
import "tools/skill_tool.dart" show SkillTool;
import "tools/turn.dart";
import "builtin_options.dart";
import "system_prompt.dart";

/// What the spinner says while the model reads the prompt: a percentage, since
/// a token count means nothing and the server's total can be zero. `cache` is
/// left out deliberately: it is why the bar starts at 80% on a second turn, and
/// explaining that is not worth a row that has to stay one line.
String readingPrompt(LlmPromptProgress progress) {
  final fraction = progress.fraction;
  return fraction == null
      ? englishWords.transcript.readingThePrompt
      : "Reading the prompt · ${(fraction * 100).round()}%";
}

/// A chat's conversation as the model sees it. Held per chat and outliving a
/// turn, which is what makes the next prompt a continuation rather than a
/// fresh task.
///
/// **What it holds is what `projectionOf` would build out of `conv.jsonl`**,
/// and [forTurn] is the only exception, for the length of one turn.
class BuiltinSession {
  final List<LlmMessage> messages = [];

  bool get isFresh => messages.isEmpty;

  /// The conversation behind the system block: what [projectionOf] builds and
  /// what parity compares, the system block above being rewritten per turn.
  List<LlmMessage> get conversation =>
      messages.skipWhile((m) => m.role == LlmRole.system).toList();

  Set<String> get loadedSkills => {
    for (final message in messages) ...[
      ?message.skill,
      for (final call in message.toolCalls) ?SkillTool.loadedBy(call),
    ],
  };

  /// The ids of the log messages whose projected wording the conversation
  /// holds: everything after these ids is either the tail to confirm or the
  /// log's new wording to append. Set by the fills that word whole histories;
  /// see `BuiltinBackend._sessionOf`.
  List<String> covered = const [];

  int coveredEntries = 0;

  /// Whether the conversation behind the system block opens with a compaction's
  /// summary turn — what the next summary folds into rather than stands in for.
  bool opensWithSummary = false;

  List<LlmMessage> get tail => conversation.sublist(coveredEntries);

  /// The fill's bookkeeping: [messages] are the log span this conversation
  /// words.
  void coveredBy(List<Message> messages) {
    covered = [for (final message in messages) message.id];
    coveredEntries = conversation.length;
  }

  void advance(int entries, List<String> ids) {
    coveredEntries += entries;
    covered = [...covered, ...ids];
  }

  /// The user's own messages of [messages], in order, as the projection worded
  /// them: what a compaction inside a turn keeps word for word above its
  /// summary, the session having no log to word them out of again. The same
  /// instances sit in [messages], so one a compaction dropped is no longer
  /// found here either.
  final List<LlmMessage> mail = [];

  /// Put the conversation back into a session that does not have it — one
  /// rewound, resumed, or belonging to a chat opened after a restart.
  ///
  /// [readFiles] stays: a resume after the step limit or a stop rebuilds the
  /// session, and clearing the stamps there refused edits to files the model
  /// had read a step before.
  void replaceWith(
    Iterable<LlmMessage> conversation, {
    List<LlmMessage> mail = const [],
  }) {
    messages
      ..clear()
      ..addAll(conversation);
    this.mail
      ..clear()
      ..addAll(mail);
  }

  /// The files the model has read, by resolved path, as they stood when it
  /// read them: what `write` and `edit` check an existing file against.
  final Map<String, FileStamp> readFiles = {};

  /// How a running turn puts what it has said into the conversation: rebuilt
  /// from the turn's own parts after every step, so nothing drifts from what
  /// the log would rebuild.
  void replaceTurn(int from, Iterable<LlmMessage> turn) => messages
    ..removeRange(from, messages.length)
    ..addAll(turn);

  /// Run [turn] with [message] in the conversation, and take it back out when
  /// the turn ends however it ends. For what a turn needs the model to see that
  /// nobody said and nothing logs — see `resume`; left in, no reload could
  /// rebuild it. By index, since the messages are freezed and an identical one
  /// earlier would be removed instead.
  Stream<T> forTurn<T>(LlmMessage message, Stream<T> Function() turn) async* {
    final at = messages.length;
    messages.add(message);
    try {
      yield* turn();
    } finally {
      // A compaction inside the turn replaced the conversation, the transient
      // message with it; nothing left to take back.
      if (at < messages.length && identical(messages[at], message)) {
        messages.removeAt(at);
      }
    }
  }
}

/// The system prompt as the message a turn sends, so the turn and the warm-up
/// that caches it cannot build two different strings: the live turn is
/// [BuiltinAgent._setSystemPrompt], the cache `createLocalPrefill`, and an
/// argument added at one site and not the other leaves a warmed prefix no chat
/// ever sends.
LlmMessage agentSystemMessage({
  required String platform,
  Profile? profile,
  Tone tone = Tone.none,
  bool citations = false,
  ToolOffer offer = const ToolOffer(),
}) => LlmMessage(
  role: LlmRole.system,
  text: systemPrompt(
    platform: platform,
    profile: profile,
    tone: tone,
    citations: citations,
    offer: offer,
  ),
);

/// The skeleton is mini-swe-agent's `DefaultAgent`, ported; the termination
/// protocol is deliberately not — see AGENTS.md, "The agent loop".
class BuiltinAgent implements Turn {
  BuiltinAgent({
    required this.session,
    this.viewer,
    this.agent = AgentDefinition.blank,
    required this.client,
    required this.shell,
    this.oneShot = false,
    required this.workspace,
    required this.projectWorkspace,
    this.environment = const {},
    this.projectFolder,
    required this.model,
    required this.approve,
    required this.answer,
    this.options = const BuiltinOptions(),
    this.approveMode,
    this.classifier,
    this.classifierFor,
    this.temperature,
    this.reasoningEffort,
    this.outputLimit = const LlmOutputLimit(),
    this.provider,
    this.delegation,
    this.inbox,
    this.rateLimitGate,
    this.caps = AgentCapabilities.full,
    this.sharedWorkspace = true,
    this.project,
    this.library,
    this.roomParticipants,
    this.mayDecline = false,
    this.webSearch,
    this.mediaTools,
    this.browser,
    this.connectors = const [],
    this.switchable = const [],
    this.seesImages = true,
    this.seesPdfs = false,
    this.attachmentsDir,
    this.readOnlyDirs = const [],
    this.browserApprove = ApproveMode.auto,
    this.browserUploads = BrowserUploadPolicy.classifier,
    this.profile,
    this.tone = Tone.none,
    this.citations = false,
    this.saveArtifact,
    this.generateImage,
    this.saveResource,
    this.packageSkill,
    this.registerTrigger,
    this.backgroundJobs,
    this.editSettings,
    this.editMcp,
    this.onShellOutput,
    this.onUsage,
    this.loadResource = noResources,
    this.steers,
    this.memory = MemorySettings.off,
    this.instructions = const [],
    Iterable<InstructionRef> largeInstructions = const [],
    this.context,
    this.summarize,
    this.userTailTokens = 0,
    this.toolResultsKept,
    this.todosBefore,
    this.recall = "",
    this.pinned = "",
    this.index = "",
    this.memoryStore,
    this.memoryChat,
    this.sandboxHelper,
    this.policy = noPolicy,
    required this.fs,
    this.dataDir,
    this.claimInstruction,
    this.goal,
    this.plan,
    this.goalReviewer,
    Asked? asked,
  }) : asked = asked ?? Asked(),
       _largeInstructions = {...largeInstructions};

  /// What the user asked this turn for, for the classifier. The caller's to
  /// say, since the session holds only its projection, dressed.
  final Asked asked;

  /// The chat's goal, read at each stop; null for a turn that keeps none. The
  /// turn never writes it: what a review finds goes out as a [GoalEvent]. See
  /// "Goals" in `packages/entoli_core/lib/model/goals.md`.
  final GoalReader? goal;

  /// The chat's plan, read at each stop; null for a turn that keeps none.
  final PlanReader? plan;

  /// The chat's plan as this turn's tools read it.
  @override
  PlanState? get planState => plan?.call();

  /// Who decides, at a stop, whether [goal] is met; null reviews nothing.
  final GoalReviewer? goalReviewer;

  /// Who this turn answers as: the participant's bare name the room routed the
  /// say to, or null for a sub-agent. The live prompt's wording must match what
  /// a reload rebuilds, so the viewer rides the agent the way the session does.
  final String? viewer;

  /// Who this turn runs as: whose instructions the prompt carries, and which of
  /// the tools [caps] leaves it is offered.
  final AgentDefinition agent;

  /// Marks an instruction file as first-reached, as a nested `AGENTS.md` read
  /// above a file mid-turn is pulled in; returning true means this turn is the
  /// one that records it. Held by the backend so one conversation records a
  /// file once; null treats every finding as new.
  @override
  final bool Function(String path)? claimInstruction;

  /// A test's sandbox helper, where the shell is a fake with no driver; the
  /// real one wins through [Shell.driverSandboxHelper] when both exist.
  @visibleForTesting
  final SandboxHelper? sandboxHelper;

  /// What the permission pages set, merged chat over project over app, read
  /// afresh at every gated call so a rule saved mid-turn covers the next call.
  final PolicyReader policy;

  @override
  final FileSystem fs;

  /// The app's own data directory. `add_directory` refuses it and anything that
  /// contains it; null only in a test that does not exercise the refusal.
  @override
  final String? dataDir;

  final BuiltinSession session;

  final LlmClient client;

  @override
  final Shell shell;

  /// Whether the agent's commands run one-shot, with none of the chat's shell
  /// state carried in or out: a sub-agent's, where a fan-out of workers wants
  /// concurrency. It reaches the shell at
  /// [shell.start] and the prompt at [agentSystemMessage], the two halves the
  /// model would otherwise be told different things about.
  final bool oneShot;

  /// Where an attachment's bytes come from when a turn is projected; defaulted
  /// because a sub-agent has no chat under it to read from.
  final ResourceLoader loadResource;

  /// What the user says to this turn while it runs; null for a sub-agent.
  final SteerInbox? steers;

  /// What this turn reads and remembers. Only the `nested` half is consulted
  /// here; the instructions block was loaded by the backend.
  @override
  final MemorySettings memory;

  /// The AGENTS.md files loaded for this chat's workspaces, already read. They
  /// go in the second system message, so the cacheable body above never
  /// changes.
  final List<InstructionFile> instructions;

  /// The memories recalled for this turn, already rendered as a block; the
  /// backend queried the store before the agent existed.
  final String recall;

  /// The pinned memories in full, and the rest of the store as an index: the
  /// always-loaded half of what [recall] loads on demand.
  final String pinned;
  final String index;

  /// The project's memory store the memory tools talk to, or null where they
  /// are not offered; null also takes the tools off the list, through [offer].
  @override
  final MemoryStore? memoryStore;

  /// What a saved memory is stamped with: the chat that wrote it. Beside
  /// [memoryStore] or neither.
  @override
  final String? memoryChat;

  /// Seeded from [instructions]; a nested file found on a read is added.
  @override
  late final LoadedInstructions loadedInstructions = LoadedInstructions(
    instructions,
  );

  /// The chat's own directory, and where the shell starts.
  @override
  final String workspace;

  /// The project's workspace, shared by every chat in the project where one is
  /// shared, the chat's own where not. Not the working directory.
  @override
  final String projectWorkspace;

  /// The project's own command variables, layered over the app-level ones by
  /// the shell; these travel here because they were resolved where the project
  /// was.
  @override
  final Map<String, String> environment;

  /// See [TurnSettings.projectFolder].
  final ProjectFolder? projectFolder;

  final String model;
  @override
  final BuiltinOptions options;
  final double? temperature;
  final String? reasoningEffort;

  /// How long each reply may be; see [LlmOutputLimit].
  final LlmOutputLimit outputLimit;

  /// The id of the provider [model] is reached through, said with each reply so
  /// the log records who wrote it; null where nobody records it.
  final String? provider;

  /// The turn's own mode where it keeps one (a sub-agent's); null reads the
  /// chat's live from [policy], so a change lands at the next call.
  final ApproveMode? approveMode;

  /// Judges a command in [ApproveMode.auto]: [classifierFor] builds the judge
  /// for the model [policy] names, and [classifier] is a fixed one, a test's.
  final PermissionClassifier? classifier;
  final PermissionClassifier? Function(ModelChoice model)? classifierFor;

  final Future<ApprovalResponse> Function(ToolApproval approval) approve;

  /// Puts the model's own questions to the user: one answer per question, null
  /// where they answered nothing.
  @override
  final Future<List<String?>> Function(AskRequest request) answer;

  /// The sub-agents and sub-sessions `task`, `send_message` and `start_session`
  /// reach, and the parent a sub-agent messages; null withholds all three.
  @override
  final Delegation? delegation;

  /// What this conversation's background work reported, which each tool
  /// result says the unheard of: a job's end, a sub-agent's answer or its
  /// word mid-run, a sub-session's reply.
  final ChatInbox? inbox;

  /// Bounds in-flight `LlmClient.stream` calls across the parent and its
  /// sub-agents and coordinates 429 backoff; null against a raw [LlmClient]
  /// (tests), where [BuiltinOptions.maxAttempts] governs 429s too.
  final RateLimitGate? rateLimitGate;

  /// What this agent is offered, resolved once by the caller; where the
  /// platform cannot run something ([shell], [webSearch], a missing
  /// [delegation] or [saveArtifact]), it is dropped below even if [caps] holds
  /// it.
  final AgentCapabilities caps;

  /// Whether the project's workspace is shared between its chats; when false
  /// the prompt names the chat's own and has no shared-workspace sentence.
  final bool sharedWorkspace;

  /// The project this turn is in, so the shell driver can resolve a per-project
  /// rootfs instance for an isolated built-in; null for the default project and
  /// user projects.
  @override
  final String? project;

  /// The project's library, the one a reload projects with, so a `/skill`
  /// message expands to the same words live as read back.
  final PromptLibrary? library;

  /// The whole skill library, both invocation halves of it, and the skills the
  /// turn's connectors bring: the prompt lists the model-invocable ones, the
  /// `skill` tool refuses the rest, and a sub-agent gets the same list.
  late final List<PromptDocument> skills = [
    ...?library?.entries(CompletionKind.skill),
    for (final connector in connectors.cast<Connector>())
      ?connector.skillDocument,
  ];

  /// The room's participants, as the project's library holds them; non-null
  /// only on an omada turn, and the one gate the tool list and the dispatch
  /// share.
  final List<PromptDocument>? roomParticipants;

  /// The turn may answer with `end_turn` rather than a reply: false where the
  /// say was the participant's alone to answer, and on a resumed turn.
  final bool mayDecline;

  /// Web search and fetch; null where none is wired drops the tools.
  @override
  final WebSearch? webSearch;

  /// The bundled PDF, media and image libraries; null where this build has
  /// none, which withholds their tools and skills.
  @override
  final MediaPorts? mediaTools;

  /// This chat's tab in the browser Settings > Agent Browser picked; null where
  /// none is picked and for a sub-agent, whose workers would share one window.
  @override
  final BrowserTab? browser;

  /// What beyond the app's own tools this turn may reach: the device's
  /// integrations switched on and granted, and the project's MCP servers.
  final List<ToolSource> connectors;

  /// The device's integrations the user could switch on, when the turn
  /// started: what `integration_enable` may ask for.
  final List<IntegrationKind> switchable;

  /// Whether the model reads images, which is what offers the browser's
  /// screenshot.
  @override
  final bool seesImages;

  /// Whether a PDF reaches the model as a document, which is what `read`
  /// answers one with.
  @override
  final bool seesPdfs;

  /// The chat's `resources/`, at the path every shell reaches it by. Read-only
  /// to the agent: a command gets it bound read-only, `write` and `edit` refuse
  /// it, and `attachment_save` is how a copy that can change is made; null for
  /// a sub-agent.
  @override
  final String? attachmentsDir;

  /// What a command may read and must not write, every shell alike: the chat's
  /// attachments and the skills and agents directories.
  @override
  final List<String> readOnlyDirs;

  /// The mode the browser's navigation and actions are gated by, in place of
  /// [approveMode]: Settings > Agent Browser's own answer. It is the classifier
  /// by default, and the standing rules still decide first.
  @override
  final ApproveMode browserApprove;

  /// Who picks what `browser_upload` sends, apart from [browserApprove]: the
  /// user can take it from the agent alone.
  final BrowserUploadPolicy browserUploads;

  /// The user's profile, appended to the system prompt as "About the user";
  /// rewritten every turn with it.
  final Profile? profile;

  /// How the turn words its replies, resolved with the profile; a sub-agent
  /// gets the parent's.
  final Tone tone;

  /// Whether the turn numbers the web pages it drew on and lists them at the
  /// end of the reply.
  final bool citations;

  /// Publishes an artifact from a workspace path to the chat's `artifacts/` dir
  /// and returns the id; null for a sub-agent, which has no viewer surface. The
  /// closure resolves the path and copies the dir; [entryFile] is the file the
  /// viewer opens.
  @override
  final Future<String> Function(
    String path,
    String entryFile, {
    String? artifactId,
  })?
  saveArtifact;

  /// Asks the image model for [prompt]; null withholds `image_generation`.
  @override
  final Future<List<LlmAttachment>> Function(String prompt)? generateImage;

  /// Saves bytes under the chat's `resources/` and returns the name; null for a
  /// sub-agent, whose images are dropped.
  final Future<String> Function(String filename, Uint8List bytes)? saveResource;

  /// Packages a skill drafted in the workspace and stages the `.skill` for the
  /// user to install; null for a sub-agent. Returns the install id.
  @override
  final Future<({String installId, String name})> Function(
    String path,
    String? name,
  )?
  packageSkill;

  /// What a running command has printed, as it prints it, for the block under
  /// its label; null for a sub-agent, whose commands are not watched.
  final void Function(String? callId, String text)? onShellOutput;

  /// What each response cost, as the provider reported it: the newest
  /// completion is the newest request's fact. Null where the provider reports
  /// nothing.
  final void Function(LlmUsage usage)? onUsage;

  /// What the trigger tools run against, or null, which withholds the trio;
  /// null on a sub-agent, which is not a chat to send into.
  @override
  final TriggerRegistry? registerTrigger;

  /// This chat's background jobs, or null, which withholds `bash`'s
  /// `background`: a sub-agent, or a shell that cannot leave a run going.
  @override
  final ChatJobs? backgroundJobs;

  /// What the customization tools write through, or null, which withholds them.
  @override
  final SettingsEditor? editSettings;

  @override
  final McpServerEditor? editMcp;

  /// [caps] with the platform's facts applied where [caps] cannot know them: a
  /// tool the device cannot run is not offered even if the turn was.
  AgentCapabilities get _offered => AgentCapabilities(
    commands: caps.commands && shell.canRunCommands,
    webSearch: caps.webSearch && webSearch != null,
    ask: caps.ask,
    // A sub-agent's work is commands; with no shell it has none to do. An
    // agent with a tools list starts none: one it started would run past it.
    task:
        caps.task &&
        delegation != null &&
        shell.canRunCommands &&
        agent.tools == null,
    artifact: caps.artifact && saveArtifact != null,
    createSkill: caps.createSkill && packageSkill != null,
    trigger: caps.trigger && registerTrigger != null,
    browser: caps.browser && browser != null && !oneShot,
    // One to ask for is reason enough: with none on yet, the agent still
    // has to be able to ask.
    integrations:
        caps.integrations &&
        (connectors.any((c) => c is Integration) || switchable.isNotEmpty),
    mcp: caps.mcp,
    media: caps.media && mediaTools != null,
  );

  /// What this turn is offered: the one value the tool list, the dispatch and
  /// the system prompt are all read from. Read per step: a skill loaded
  /// mid-turn opens its tools on the next.
  ToolOffer get offer => ToolOffer(
    caps: _offered,
    skills: skills,
    memory: memoryStore != null,
    images: generateImage != null && saveResource != null,
    screenshots: seesImages && saveResource != null,
    uploads: browserUploads,
    trustedInput: browser?.trustedInput ?? true,
    oneShot: oneShot,
    sandboxed: gate.helper != null,
    background: backgroundJobs != null,
    sessions: caps.task && (delegation?.startsSessions ?? false),
    parent: delegation?.hasParent ?? false,
    participants: roomParticipants,
    mayDecline: mayDecline,
    editsSettings: editSettings != null,
    editsMcp: editMcp != null,
    loadedSkills: session.loadedSkills,
    attachments: attachmentsDir != null,
    connectors: connectors,
    switchable: switchable,
    agent: agent,
  );

  /// What the model may call this step, worked out once at its head.
  List<AgentTool> _tools = const [];

  /// [_tools] as the request carries them, their prose resolved.
  List<LlmTool> _definitions = const [];

  /// What [_definitions] take of the context.
  int _toolTokens = 0;

  /// Which persisted writable directories grant anything this turn, each looked
  /// up once rather than per call.
  final Map<String, bool> _grantable = {};

  /// [policy] less the persisted writable directories that grant nothing here
  /// (`grantsNow`), so the folders the model is told are the ones the sandbox
  /// carries.
  Future<StandingPermissions> _grantedPolicy() async {
    final read = await policy();
    final home = shell.machineHome;
    return read.copyWith(
      writableDirs: [
        for (final dir in read.writableDirs)
          if (_grantable.putIfAbsent(
            dir,
            () => grantsNow(
              fs,
              dir,
              dataDir: dataDir,
              home: home,
              workspaces: [workspace, projectWorkspace],
            ),
          ))
            dir,
      ],
    );
  }

  @override
  final GrantNudges grantNudges = GrantNudges();

  @override
  TodoList? todos;

  @override
  late final ApprovalGate gate = ApprovalGate(
    policy: _grantedPolicy,
    approveMode: approveMode,
    classifierFor: classifierFor ?? (_) => classifier,
    approve: approve,
    workspace: workspace,
    projectWorkspace: projectWorkspace,
    shell: shell,
    resolvePath: resolvePath,
    cancelled: () => _cancelled,
    stopped: _stopped.future,
    sandboxHelper: sandboxHelper,
    request: _classifierRequest,
  );

  /// The judge's inputs for [callId]; a one-shot agent keeps no plan, so a
  /// sub-agent's request is its task and its own calls.
  Future<ClassifierRequest?> _classifierRequest(String callId) async =>
      ClassifierRequest.of(
        asked: _asked,
        goal: _standingGoal()?.objective,
        task: oneShot ? null : await _planTask(),
        calls: _callsBefore(callId),
      );

  /// [asked], with what the user steered into the running turn and answered
  /// in it.
  late Asked _asked = asked;

  /// The session's calls, every step since the last compaction but the one
  /// running, then the running step's up to [callId], by id.
  List<ClassifierCall> _callsBefore(String callId) {
    final seen = <String>{};
    return [
          for (final m in session.messages)
            if (m.role == LlmRole.assistant) ...m.toolCalls,
          ..._stepCalls,
        ]
        .takeWhile((call) => call.id != callId)
        .where((call) => seen.add(call.id))
        .map(
          (call) => (
            tool: call.name,
            argumentsJson: call.argumentsJson,
            refused: _refused[call.id] ?? const <String>[],
          ),
        )
        .toList();
  }

  /// What the sandbox refused each call of this session, by call id.
  final Map<String, List<String>> _refused = {};

  /// The running step's calls, which the session holds only once the next
  /// request is built.
  List<LlmToolCall> _stepCalls = const [];

  /// The plan's task in progress, read once and kept until a call that can
  /// write the plan has run; a `bash` rewriting it is missed until the next
  /// writer. A plan the user paused or ended has no current task.
  Future<String?> _planTask() async {
    if (planState case PlanState(isActive: false)) return null;
    return _planTaskHeld ??= readPlanForStop(
      this,
    ).then((plan) => plan?.inProgress?.text);
  }

  Future<String?>? _planTaskHeld;

  /// Whether the call last dispatched could write the plan, which makes
  /// [_planTaskHeld] stale.
  bool _plannedLast = false;

  /// Resolve a file-tool path through the workspaces, the guest root and the
  /// shell's home.
  @override
  String resolvePath(String path) => resolveWorkspacePath(
    path,
    workspace,
    projectWorkspace,
    guestRoot: shell.guestRoot,
    homePath: shell.homeFor(projectWorkspace),
  );

  @override
  Map<String, FileStamp> get readFiles => session.readFiles;

  bool _cancelled = false;
  final Completer<void> _stopped = Completer();

  @override
  bool get cancelled => _cancelled;

  @override
  Future<T?> untilStopped<T>(Future<T> wait) =>
      Future.any([wait, _stopped.future.then((_) => null)]);

  /// [source] until the turn is stopped or the user asks to be heard now: a
  /// model thinking in silence sends no chunk the loop could notice either on,
  /// so both drop the request. What a preempt ends, the next step reads.
  Stream<T> _untilStoppedStream<T>(Stream<T> source) {
    late final StreamSubscription<T> sub;
    late final StreamSubscription<void> stop;
    late final StreamController<T> out;
    final inbox = steers;
    // The source's cancel is not awaited: that would wait on the request.
    void end() {
      inbox?.preempts.removeListener(end);
      unawaited(stop.cancel());
      unawaited(sub.cancel());
      unawaited(out.close());
    }

    out = StreamController<T>(
      onListen: () {
        sub = source.listen(out.add, onError: out.addError, onDone: end);
        stop = _stopped.future.asStream().listen((_) => end());
        inbox?.preempts.addListener(end);
      },
      onPause: () => sub.pause(),
      onResume: () => sub.resume(),
      onCancel: end,
    );
    return out.stream;
  }

  /// Set by an `end_turn` call: the loop stops after the batch it was in.
  bool _ended = false;

  @override
  void endTurn() => _ended = true;

  /// What the turn is waiting on, by call: what a stop stops, and what a steer
  /// read now moves to the background.
  final _actions = <String, TurnAction>{};

  /// The inbox's preempt count when this step began: a later one is the user
  /// asking to be heard now, which ends what the step is waiting on.
  int _preemptedAt = 0;

  bool get _preempted => (steers?.preempts.value ?? 0) != _preemptedAt;

  @override
  bool get preempted => _preempted;

  /// The step now running starts here: a preempt older than this is one the
  /// box was already read for.
  void _markPreempted() => _preemptedAt = steers?.preempts.value ?? 0;

  @override
  Future<ShellResult> perform(TurnAction action) async {
    _actions[action.callId] = action;
    final inbox = steers;
    void preempt() {
      if (!action.canBackground) return;
      unawaited(
        action.background().catchError((Object e) {
          logFailure(
            "agent",
            "call ${action.callId} could not be moved to the background",
            e,
          );
          return false;
        }),
      );
    }

    inbox?.preempts.addListener(preempt);
    // A steer read now that landed before this call began.
    if (_preempted && action.canBackground) preempt();
    if (onShellOutput case final report?) {
      watchShellOutput(action.output, action.result, (text) {
        report(action.callId, text);
      });
    }
    try {
      return await action.result;
    } finally {
      inbox?.preempts.removeListener(preempt);
      _actions.remove(action.callId);
    }
  }

  /// One step's scratch: what the model call produced. Fields because an
  /// `async*` method has no return value of its own.
  LlmCompletion? _completion;
  ({Object error, StackTrace? trace})? _queryError;

  /// Stop the turn, killing whatever is running: a build left going is not
  /// aborted, and neither is a fan-out of sub-agents.
  Future<void> cancel() async {
    _cancelled = true;
    if (!_stopped.isCompleted) _stopped.complete();
    for (final action in [..._actions.values]) {
      await action.stop();
    }
    await delegation?.cancel();
  }

  /// [prompt] is the message being logged for this turn, projected rather than
  /// worded here — see [projectionOf]; [mayDress] is the caller's dress
  /// decision. [mentions] are the agents the message's `@agent` mentions name.
  Stream<AgentEvent> run(
    Message prompt, {
    List<String> mentions = const [],
    bool mayDress = false,
  }) async* {
    await _openTurn(prompt, mayDress, mentions);
    yield* _recorded(_loop)();
  }

  /// [run] without the task: the session already holds what the interrupted
  /// turn did, so all this adds is the reason it is asked again — not even that
  /// where the session ends in a user message, a turn killed before the model
  /// was ever called. The reason is this turn's, through
  /// [BuiltinSession.forTurn], since nothing logs it.
  Stream<AgentEvent> resume({List<String> mentions = const []}) async* {
    await _setSystemPrompt(mentions);
    final turn = _recorded(_loop);
    // Wrapped either way: the branch decides whether the reason goes in, not
    // whether the turn is recorded.
    yield* session.messages.lastOrNull?.role == LlmRole.user
        ? turn()
        : session.forTurn(
            const LlmMessage(role: LlmRole.user, text: continueTask),
            turn,
          );
  }

  /// [turn]'s events, through a recorder on their way out, with the session's
  /// turn half rebuilt from them as they land; a `yield` suspends the loop
  /// until its consumer takes the event, so everything a step produced is a
  /// part before the next step builds its request. Both pieces of state are the
  /// closure's rather than the agent's, so two turns cannot write over each
  /// other. The boundary is read here because the prompt and a resume's reason
  /// are in place by now; the parts start empty since what came before is
  /// already projected.
  Stream<AgentEvent> Function() _recorded(Stream<AgentEvent> Function() turn) =>
      () async* {
        // A plan read in an earlier turn is not this one's, nor what was
        // steered into it.
        _planTaskHeld = null;
        _asked = asked;
        _stepCalls = const [];
        _counted = null;
        _compactionFailed = false;
        var said = TurnRecorder.parts();
        var from = session.messages.length;
        void sayWhatWasSaid() {
          said.flushDeltas();
          session.replaceTurn(
            from,
            assistantMessages(
              said.parts,
              files: _images,
              resourcesDir: attachmentsDir,
              library: library,
            ),
          );
        }

        // After a compaction the session holds the summary and nothing of the
        // reply: what is said from here is a tail of its own, worded the way a
        // reload words the parts the marker left after its cut.
        void restartTurn() {
          from = session.messages.length;
          said.dispose();
          said = TurnRecorder.parts();
        }

        _sayWhatWasSaid = sayWhatWasSaid;
        try {
          await for (final event in turn()) {
            if (event case InstructionsReadEvent(:final files)) {
              _largeInstructions.addAll(files.where((file) => file.isLarge));
            }
            if (event case CompactionEvent(
              :final summary,
            ) when summary != null) {
              restartTurn();
            }
            said.handle(event);
            yield event;
          }
        } finally {
          // Once more at the end, for the step that produced no further
          // request to be built for — and on a cancel, so the session holds
          // what did happen.
          sayWhatWasSaid();
          said.dispose();
        }
      };

  /// How many times this turn was told it stopped with work unfinished, in
  /// all and by each tool.
  int _nudges = 0;
  final _nudgesBy = <String, int>{};

  /// How many times a turn is told its work is unfinished before a reply with
  /// no tool call ends it anyway: twice is room to carry on after a progress
  /// report, and not a loop against a model that means to stop.
  static const maxStopNudges = 2;

  /// What to tell a reply that ended with no tool call, where the plan has no
  /// note of its own: the first offered tool's word on what is left, or else
  /// the provider's.
  Future<String?> _unfinished(LlmStop stop) async {
    for (final tool in _tools) {
      // By name: the tools are built afresh each step.
      final told = _nudgesBy[tool.name] ?? 0;
      if (told >= tool.stopNudges) continue;
      final left = await tool.beforeStop(this);
      if (left != null) {
        _nudgesBy[tool.name] = told + 1;
        return left;
      }
    }
    return stop == LlmStop.unfinished ? saidButNotDone : null;
  }

  static const _refusal = LlmException(
    "The provider refused to answer this request.",
  );

  /// Why a reply that ended [stop] is not one the turn can go on from, or
  /// null for one it can.
  String? _endedShort(LlmStop stop) => switch (stop) {
    LlmStop.truncated => switch (outputLimit) {
      LlmOutputLimit(capped: true, :final length) =>
        "The reply was cut off at your maximum response length "
            "($length tokens). Raise it under Settings > LLMs, or press "
            "Continue.",
      _ =>
        "The reply was cut off at the model's maximum response length. "
            "Press Continue to carry on.",
    },
    LlmStop.refused => "${client.named(_refusal)}",
    _ => null,
  };

  @visibleForTesting
  static final saidButNotDone = systemNotification([
    "Your last reply said what you would do next but made no tool call, so "
        "nothing was done. Do it now, or, if you meant to stop, give the user "
        "your answer.",
  ]);

  /// The running turn's rebuild, set by [_recorded] and called by the loop.
  void Function() _sayWhatWasSaid = _nothingSaidYet;

  static void _nothingSaidYet() {}

  /// This turn's half of the conversation, rebuilt from what it has said: the
  /// only thing that writes to [session] during a turn.
  Stream<AgentEvent> _loop() async* {
    _markPreempted();
    // A scope the session opened in an earlier turn is readied again: what
    // readied it, an MCP server's connection, may have gone since.
    for (final scope in toolScopesOf(offer)) {
      if (scope.isOpen(offer)) await scope.prepare(this, offer);
    }
    final limit = options.stepLimit;
    final lastStep = options.hasStepLimit ? limit - 1 : null;
    for (var step = 0; lastStep == null || step <= lastStep; step++) {
      final last = step == lastStep;
      if (_cancelled) break;
      // Only after a step that ran tools: before the first, the prompt has
      // just gone, and a reply that ran none ends the turn, leaving what was
      // said to be queued as a turn of its own.
      if (step > 0) {
        yield* _steered();
        // The box is read: a preempt older than this step was one it was for.
        _markPreempted();
      }
      _sayWhatWasSaid();

      _completion = null;
      _queryError = null;
      _tools = offeredTools(offer);
      _definitions = toolDefinitions(offer, _tools);
      _toolTokens =
          jsonEncode([
            for (final t in _definitions)
              {
                "name": t.name,
                "description": t.description,
                "schema": t.schema,
              },
          ]).length ~/
          charsPerToken;
      // The request this step would send is measured before it is named, so
      // what the cut covers is what has already been said and nothing of the
      // response about to start.
      final noRoom = step == 0 ? _noRoom : null;
      if (noRoom == null && _overBudget) {
        yield* _compactSession();
        if (_cancelled) break;
      }

      // One response per step, named before it starts: what streams out of it
      // is stamped with this, so the turn can be handed back to a provider a
      // response at a time.
      yield ResponseStart(const Uuid().v4());

      if (noRoom != null) {
        yield ErrorEvent(noRoom);
        break;
      }
      // A steer read now that landed while the request was being prepared is
      // read before anything is asked.
      if (_preempted) continue;
      yield* _query();
      if (_cancelled) break;
      if (_queryError case (:final error, :final trace)?) {
        yield ErrorEvent(
          "$error",
          retryable: error is LlmException && error.retryable,
          trace: trace?.toString(),
        );
        break;
      }
      final completion = _completion;
      if (completion == null) {
        if (_preempted) {
          // Cut for a steer read now: what was said stays in the reply and
          // the box is read at the top of the next step.
          _sayWhatWasSaid();
          continue;
        }
        break;
      }

      // A reply cut off or refused is not an answer, and its calls do not run:
      // the last of a cut-off reply's may be half its arguments. Not retryable:
      // the same request meets the same limit, or the same refusal.
      if (_endedShort(completion.stop) case final why?) {
        yield ErrorEvent(why);
        break;
      }

      // A reply with no tool calls is the finished answer, except work known to
      // be unfinished: the plan's tasks-left note, another tool's nudge, or a
      // reply the provider marked as not its answer. The model is told, a
      // bounded number of times, and stopping to ask is `ask_user`'s. Past
      // those, a goal: a reply the reviewer finds short is sent back with the
      // reason, each send-back a step. One tracked work speaks at a stop: an
      // active goal takes it over from the plan, which a chat holds beside no
      // goal — a `PLAN.md` with no record gives way the same way.
      if (completion.message.toolCalls.isEmpty) {
        final standing = _standingGoal();
        if (_nudges < maxStopNudges && !last) {
          final left =
              (_planHanded && standing == null
                  ? (await PlanStop.read(this))?.note(offer)
                  : null) ??
              await _unfinished(completion.stop);
          if (left != null) {
            _nudges++;
            yield _nudge(left);
            continue;
          }
        }
        final asked = goalReviewer == null ? null : standing;
        if (last || asked == null) break;
        // The reply that stopped is in the session before the reviewer reads
        // it.
        _sayWhatWasSaid();
        yield StatusEvent(englishWords.transcript.checkingTheGoal);
        final review = await _reviewGoal(asked);
        yield const StatusEvent(null);
        if (review != null) yield review.event;
        if (review != null && review.carriesOn && !_cancelled) continue;
        break;
      }

      yield* _executeAll(completion.message.toolCalls);
      _actedSinceReview = true;
      if (_cancelled || _ended) break;
      // A steer read now landed during the batch: its next boundary is this
      // one, before the model is asked again.
      if (_preempted) continue;

      if (last) {
        yield StepLimitEvent(limit);
      }
    }

    yield const DoneEvent();
  }

  /// [text] said to the turn as the app, a step boundary's steer.
  static SteerEvent _nudge(String text) => SteerEvent(
    Message(
      id: const Uuid().v4(),
      role: MessageRole.user,
      createdAt: DateTime.now(),
      parts: [MessagePart.text(text: text)],
    ),
  );

  /// Whether the model called a tool since the goal last sent it back — or,
  /// before then, this turn.
  bool _actedSinceReview = false;

  /// Reviews in a row this turn that sent back a model that had done nothing
  /// since the last.
  int _stalls = 0;

  /// The chat's goal while it is active, reviewed or not.
  ChatGoal? _standingGoal() => switch (goal?.call()) {
    final asked? when asked.isActive => asked,
    _ => null,
  };

  /// Whether this turn was handed the plan's tools, asked of `plan_done` (the
  /// task list shares their group): a sub-agent, or an agent without them, is
  /// not given the plan's tasks-left note.
  bool get _planHanded => _tools.any((tool) => tool.name == planDoneToolName);

  /// The stop just made, put to the reviewer against [asked]: met or blocked
  /// ends the goal's run and the turn, short of it the turn carries on with the
  /// reviewer's reason; null says nothing and ends the turn. The goal is read
  /// again after the review, so a change the user made while it read stands.
  Future<({AgentEvent event, bool carriesOn})?> _reviewGoal(
    ChatGoal asked,
  ) async {
    final verdict = await untilStopped(
      goalReviewer!.review(asked.objective, session.messages),
    );
    if (verdict == null || _cancelled) return null;
    final current = _standingGoal();
    if (current == null || current.objective != asked.objective) return null;
    final objective = current.objective;
    GoalEvent ends(GoalChange change, String reason) =>
        GoalEvent(change, objective, reason: reason);
    switch (verdict.kind) {
      case GoalVerdictKind.met:
        return (event: ends(GoalChange.met, verdict.reason), carriesOn: false);
      case GoalVerdictKind.blocked:
        return (
          event: ends(GoalChange.blocked, verdict.reason),
          carriesOn: false,
        );
      case GoalVerdictKind.carryOn:
        // No cap on rounds of its own: a send-back is a step of this turn,
        // so the step limit the user set is what bounds a run of them.
        _stalls = _actedSinceReview ? 0 : _stalls + 1;
        if (_stalls >= maxGoalStalls) {
          return (
            event: ends(
              GoalChange.paused,
              "The agent stopped $_stalls times in a row without doing "
              "anything. ${verdict.reason}",
            ),
            carriesOn: false,
          );
        }
        _actedSinceReview = false;
        return (
          event: _nudge(goalNudge(objective, verdict.reason, verdict.next)),
          carriesOn: true,
        );
    }
  }

  /// What the user said since the last step, recorded so the rebuild below
  /// words it; its images are loaded first, since the rebuild is synchronous.
  Stream<AgentEvent> _steered() async* {
    // Again after each yield: a say offered while the last one is handed over
    // is read at this boundary too, not the next.
    while (true) {
      final said = steers?.take() ?? const <Message>[];
      if (said.isEmpty) return;
      final loaded = await Future.wait(
        said.map((s) => attachmentsOf(s, loadResource)),
      );
      for (final images in loaded) {
        _images.addAll(images);
      }
      for (final s in said) {
        _asked = _asked.steer(s.plainText);
        yield SteerEvent(s);
      }
    }
  }

  Future<void> _openTurn(
    Message prompt,
    bool mayDress,
    List<String> mentions,
  ) async {
    await _setSystemPrompt(mentions);
    // The wording the live turn sends is the wording a reload rebuilds: both
    // call the projection, and the dress decision is the caller's; see "The
    // room and its participants".
    session.messages.addAll(
      await projectionOf(
        [prompt],
        first: mayDress,
        viewer: viewer,
        load: loadResource,
        resourcesDir: attachmentsDir,
        library: library,
        mail: session.mail,
      ),
    );
  }

  /// The system prompt is rewritten every turn rather than once, so an `@agent`
  /// mention applies to the turn that used it, and a resumed turn runs under
  /// the prompt the turn it continues ran under.
  ///
  /// Two messages, not one: splitting the body from the workspace leaves the
  /// body a prefix two chats share to the byte, which is what the warm-up
  /// warms. A chat template renders one system block, so `mergeLeadingSystem`
  /// joins them on the way out. The folders the policy grants are read here,
  /// once per turn, and none is named where the gate confines nothing.
  Future<void> _setSystemPrompt(List<String> mentions) async {
    final policy = await _grantedPolicy();
    // Named only while granted: the prompt tells the model to write there.
    final folder = switch (projectFolder) {
      final f? when policy.writableDirs.contains(f.path) => f,
      _ => null,
    };
    final folderDirs = folder?.writableDirs ?? const <String>[];
    final workFolders = gate.confines(policy)
        ? [
            for (final dir in policy.writableDirs)
              if (!folderDirs.contains(dir)) dir,
          ]
        : const <String>[];
    final offer = this.offer;
    // A participant is told its handle whatever its file says. A mention
    // delegates only to an agent outside the room, where the turn has `task`.
    final viewer = this.viewer;
    final turn = turnPrompt(
      workspace: workspace,
      projectWorkspace: projectWorkspace,
      agentPrompt: viewer == null
          ? (agent.instructions.isEmpty ? null : agent.instructions)
          : participantInstructions(viewer, agent.instructions),
      // A mention hands work to an agent not in the room. In an Omada room
      // every library agent is a member, so its turn is the room's to
      // schedule and `task` stays for private sub-agents alone.
      delegates: offer.reachesSubAgents
          ? [
              for (final name in mentions)
                if (name != viewer) name,
            ]
          : const [],
      instructions: renderInstructions(instructions),
      pinned: pinned,
      index: index,
      recall: recall,
      canRunCommands: offer.caps.commands,
      sharedWorkspace: sharedWorkspace,
      projectHome: shell.projectHome,
      guestRoot: shell.guestRoot,
      homePath: shell.homeFor(projectWorkspace),
      workFolders: workFolders,
      projectFolder: folder,
    );
    final head = [
      agentSystemMessage(
        platform: shell.platformDescription,
        profile: profile,
        tone: tone,
        citations: citations,
        offer: offer,
      ),
      LlmMessage(role: LlmRole.system, text: turn),
    ];
    final replacing = session.messages
        .takeWhile((m) => m.role == LlmRole.system)
        .length;
    session.messages.replaceRange(0, replacing, head);
  }

  /// Every call the model made gets an answer, including the ones we never ran:
  /// a provider that sees a tool call with no result rejects the next turn.
  ///
  /// A batched tool's calls run together once every other call has, in order;
  /// the session messages are answered in the calls' original order regardless.
  Stream<AgentEvent> _executeAll(List<LlmToolCall> calls) async* {
    _stepCalls = calls;
    final tools = {for (final tool in _tools) tool.name: tool};
    final batches = <AgentTool, List<LlmToolCall>>{};
    for (final call in calls) {
      final tool = tools[call.name];
      if (tool != null && tool.batched) {
        (batches[tool] ??= []).add(call);
        continue;
      }
      gate.nextCall();
      if (_plannedLast) _planTaskHeld = null;
      _plannedLast = writesPlan(call.name);
      // A steer read now ends the batch where it stands: what ran answers, and
      // what did not is answered as not executed so the model is not rejected.
      if (_cancelled || _preempted) {
        // The call as well as the answer: a result whose call is not in the
        // parts is a result the projection has nothing to pair it to.
        yield* toolRejected(call, notExecuted);
        continue;
      }
      if (tool?.runningLabel case final label?) {
        yield StatusEvent(label.english);
      }
      final ran = tool == null
          ? toolRejected(call, notHanded(call.name, offer))
          : tool.run(call, this);
      final saved = _savingLarge(tool?.inlineLimit, {call.id}, ran);
      final pathNote = _pathNote(call);
      await for (var event in saved) {
        if (event is ToolResultEvent && event.result.callId == call.id) {
          event = _withNotes(event, pathNote);
          if (event.result.violations.isNotEmpty) {
            _refused[event.result.callId] = event.result.violations;
          }
          if (UserAnswer.to(call.name, call.argumentsJson, event.result)
              case final answer?) {
            _asked = _asked.answer(answer);
          }
        }
        yield event;
      }
    }
    for (final MapEntry(key: tool, value: batch) in batches.entries) {
      if (tool.runningLabel case final label?) yield StatusEvent(label.english);
      final ids = {for (final call in batch) call.id};
      await for (final event in _savingLarge(
        tool.inlineLimit,
        ids,
        tool.runAll(batch, this),
      )) {
        yield event is ToolResultEvent && ids.contains(event.result.callId)
            ? _withNotes(event, null)
            : event;
      }
    }
  }

  /// [events] with each result of [calls] longer than [limit] saved to a file
  /// in the chat's workspace, its path on the result, in one place for every
  /// tool. See "Tools".
  Stream<AgentEvent> _savingLarge(
    int? limit,
    Set<String> calls,
    Stream<AgentEvent> events,
  ) async* {
    await for (final event in events) {
      if (event is ToolResultEvent &&
          calls.contains(event.result.callId) &&
          event.result.outputFile == null) {
        final path = await saveIfLarge(
          fs,
          event.result.output,
          limit,
          callId: event.result.callId,
          workspace: workspace,
          projectWorkspace: projectWorkspace,
          guestRoot: shell.guestRoot,
        );
        if (path != null) {
          yield ToolResultEvent(event.result.copyWith(outputFile: path));
          continue;
        }
      }
      yield event;
    }
  }

  /// [event] with what its result should also say carried on it: the workspace
  /// variable its call's path named, and what the background work reported.
  ToolResultEvent _withNotes(ToolResultEvent event, String? pathNote) {
    final notes = [
      if (event.result.returnCode == 0) ?pathNote,
      // A result after the stop may not be kept: the notes wait for a turn.
      if (!_cancelled) ...?inbox?.takeNotes(),
    ];
    return notes.isEmpty
        ? event
        : ToolResultEvent(
            event.result.copyWith(notes: [...event.result.notes, ...notes]),
          );
  }

  /// The note [call]'s `path` argument earns when it names a workspace by its
  /// variable; null for every other call.
  static String? _pathNote(LlmToolCall call) {
    if (!call.argumentsJson.contains(r"$ENTOLI_") &&
        !call.argumentsJson.contains(r"${ENTOLI_")) {
      return null;
    }
    try {
      final args = jsonDecode(call.argumentsJson);
      final path = args is Map ? args["path"] : null;
      return path is String ? workspaceVariableNote(path) : null;
    } on FormatException {
      return null;
    }
  }

  /// Images saved this session, by resource: the bytes the projection hands
  /// back to the model on the result that made them, as a reload reads them.
  final _images = <String, LlmAttachment>{};

  @override
  bool get savesResources => saveResource != null;

  @override
  Future<ImageEvent> saved(LlmAttachment image) async {
    final resource = await saveResource!(image.filename, image.bytes);
    _images[resource] = image;
    return ImageEvent(
      FilePart(
        resource: resource,
        filename: image.filename,
        mimeType: image.mimeType,
      ),
    );
  }

  /// Fixed for the turn, unlike the rest of [_contextOf], which every model
  /// call measures again.
  late final _profileTokens =
      (profileSection(profile) + styleSection(tone, citations)).length ~/ 4;
  late final _instructionTokens = userInstructionChars(instructions) ~/ 4;

  /// The large files in front of the model: the ones the backend found, and
  /// any a read pulls in.
  final Set<InstructionRef> _largeInstructions;

  /// What this chat may put in one request, and where it compacts inside it.
  /// Null is no limit known.
  final ContextBudget? context;

  /// The backend's summarizer, for a step that would cross the budget; null
  /// leaves the turn to send what it holds.
  final Summarize? summarize;

  /// How many tokens of the user's own recent messages a summary this turn
  /// takes keeps word for word above itself. Zero keeps none.
  final int userTailTokens;

  /// How many of the newest tool results a request keeps whole, off where
  /// null: the rest are sent as a note that they were dropped.
  final int? toolResultsKept;

  /// The chat's newest task list as the turn began: what a compaction the turn
  /// takes carries where the turn wrote none of its own, the way the
  /// projection words one its summary swallowed.
  final TodoList? todosBefore;

  /// The last reply's context as its provider counted it, and the estimate of
  /// the conversation it answered: what the next request adds to is measured
  /// from these. Null before the turn's first reported reply, and after a
  /// compaction whose summary no provider has counted yet.
  ({int reported, int at})? _counted;

  /// Whether a summary this turn asked for came back empty, so the steps after
  /// it are not asked again: a summarizer that failed once is not retried at
  /// every step below it.
  bool _compactionFailed = false;

  int get _systemTokens => estimateTokens(
    session.messages.takeWhile((m) => m.role == LlmRole.system).toList(),
  );

  /// How the old tool results are elided, where the user asked for that.
  ToolResultElision? get _elision => switch (toolResultsKept) {
    final keep? => ToolResultElision(keep),
    null => null,
  };

  /// The conversation as a request sends it: the session's, with the old tool
  /// results elided. The session keeps every result, so a change to the
  /// setting lands on the next step.
  List<LlmMessage> get _wireConversation =>
      _elision?.apply(session.conversation) ?? session.conversation;

  /// The whole request: the system prompt above [_wireConversation].
  List<LlmMessage> get _wire =>
      _elision?.apply(session.messages) ?? session.messages;

  /// Why the instruction files leave the conversation no room in this model, or
  /// null where they do not: compacting cannot help, since they are sent whole
  /// on every request. Files that would fit but for a system prompt and tools
  /// that fill the model by themselves are not to blame.
  String? get _noRoom {
    final limit = context?.limit;
    if (limit == null) return null;
    final fixed = _systemTokens + _toolTokens;
    if (_instructionTokens < limit &&
        (fixed < limit || fixed - _instructionTokens >= limit)) {
      return null;
    }
    return "This model is too small for your instruction files. They take "
        "about ${tokenCount(_instructionTokens)} tokens, which leaves no room "
        "for the conversation. Choose a model with a larger context window, "
        "or trim your AGENTS.md files.";
  }

  /// Whether the request this step is about to send reaches the auto-compact
  /// line: the provider's count for the last reply, plus an estimate of what
  /// the conversation has gained since. A provider that reported nothing is
  /// not guessed at, as between turns.
  bool get _overBudget {
    final budget = context;
    final counted = _counted;
    if (budget == null ||
        counted == null ||
        summarize == null ||
        _compactionFailed) {
      return false;
    }
    final delta = estimateTokens(_wireConversation) - counted.at;
    return budget.crosses(
      counted.reported + (delta < 0 ? 0 : delta),
      reserve: outputLimit.tokens,
    );
  }

  /// The task list a summary has to carry, as the projection words one it
  /// swallowed: this turn's own where it wrote one, the chat's from before the
  /// turn otherwise, and only while tasks are open.
  String? _carriedTodos() => (todos ?? todosBefore)?.carriedIfOpen;

  /// The user's own recent messages [session] still holds, within
  /// [userTailTokens]: newest first while they fit, in the order they were
  /// said. The same rule the projection keeps them by, so a reload of the
  /// marker this compaction writes words the same conversation.
  List<LlmMessage> _keptMail() {
    if (userTailTokens <= 0) return const [];
    final kept = <LlmMessage>[];
    var left = userTailTokens;
    for (final said in session.mail.reversed) {
      if (!session.messages.contains(said)) continue;
      final cost = estimateTokens([said]);
      if (cost > left) break;
      left -= cost;
      kept.add(said);
    }
    return kept.reversed.toList();
  }

  /// Replace the conversation by a summary of itself before the next request
  /// goes out, and leave the marker for the turn to write. A summarizer that
  /// fails leaves the conversation as it was, says so on the chat and stops
  /// the turn asking again.
  Stream<AgentEvent> _compactSession() async* {
    final summarize = this.summarize;
    if (summarize == null) return;
    yield StatusEvent(englishWords.transcript.compactingTheConversation);
    final outcome = await untilStopped(
      summarize(session.conversation, folds: session.opensWithSummary),
    );
    if (_cancelled || outcome == null) return;
    switch (outcome) {
      case SummaryFailed(:final reason):
        _compactionFailed = true;
        logFailure("compact", "a turn's compaction failed: $reason");
        yield CompactionEvent.failed(reason);
      case Summarized(:final text):
        final system = session.messages
            .takeWhile((m) => m.role == LlmRole.system)
            .toList();
        // What the summary keeps word for word above itself, as the projection
        // words it: the user's own messages the session still holds, newest
        // while they fit the budget, whole messages only.
        final kept = _keptMail();
        session.replaceWith([
          ...system,
          ...kept,
          summaryTurn(text, carried: _carriedTodos()),
        ], mail: kept);
        session.opensWithSummary = true;
        // The summary turn stands for every message through the cut; the parts
        // the marker leaves after it are the turn's next ones.
        session.coveredEntries = session.conversation.length;
        _counted = null;
        yield CompactionEvent(
          summary: text,
          chatTokens: estimateTokens(session.conversation),
        );
    }
  }

  /// What the request [completion] answered held, its reply counted in the
  /// chat so the estimate covers what the provider's count does.
  ContextUsage _contextOf(LlmCompletion completion) {
    return ContextUsage(
      system: _systemTokens - _profileTokens - _instructionTokens,
      tools: _toolTokens,
      profile: _profileTokens,
      instructions: _instructionTokens,
      largeInstructions: [..._largeInstructions],
      chat: estimateTokens([..._wireConversation, completion.message]),
      reported: completion.usage?.contextTokens,
    );
  }

  /// Stream one model call, turning its chunks into events and leaving what it
  /// produced in [_completion] or [_queryError]. A request that fails before it
  /// produced anything is tried again; one that fails halfway is reported. A
  /// 429 takes the shared [rateLimitGate] path where one is present, bounded by
  /// the gate's wall-clock budget rather than [BuiltinOptions.maxAttempts].
  Stream<AgentEvent> _query() async* {
    var attempt = 1;
    while (true) {
      var produced = false;
      var textStreamed = false;
      var reasoningClosed = false;
      DateTime? thinkingSince;
      String? signature;
      String? said;

      // Said before the request goes out, because that is where the wait
      // starts; a local provider's progress replaces it within a second.
      yield StatusEvent(englishWords.transcript.thinking);

      try {
        await for (final chunk in _untilStoppedStream(
          client.stream(
            _wire,
            model: model,
            tools: _definitions,
            temperature: temperature,
            reasoningEffort: reasoningEffort,
            outputLimit: outputLimit,
          ),
        )) {
          if (_cancelled) return;
          switch (chunk) {
            case LlmPromptProgress():
              // Only llama.cpp sends these, and only while it is still reading
              // the prompt. Held and compared rather than forwarded: the server
              // sends one per batch, and a percentage that has not moved would
              // redraw the whole message list for an identical row.
              final reading = readingPrompt(chunk);
              if (reading != said) {
                said = reading;
                yield StatusEvent(reading);
              }

            case LlmReasoningChunk(:final text):
              produced = true;
              // The thinking block itself says the rest from here.
              if (thinkingSince == null) yield const StatusEvent(null);
              thinkingSince ??= DateTime.now();
              yield ReasoningDelta(text);

            case LlmReasoningSignature():
              signature = chunk.signature;

            case LlmTextChunk(:final text):
              produced = true;
              // The caret says it from here.
              if (!textStreamed) yield const StatusEvent(null);
              textStreamed = true;
              // Thinking ended when the reply started, not when the call did.
              if (thinkingSince != null) {
                yield ReasoningEnd(
                  duration: DateTime.now().difference(thinkingSince),
                  signature: signature,
                );
                thinkingSince = null;
                reasoningClosed = true;
              }
              yield TextDelta(text);

            case LlmCompletion():
              signature ??= chunk.message.reasoningSignature;
              if (thinkingSince != null) {
                yield ReasoningEnd(
                  duration: DateTime.now().difference(thinkingSince),
                  signature: signature,
                );
                reasoningClosed = true;
              } else if (!reasoningClosed && chunk.message.reasoning != null) {
                // A provider that reports thinking only once it is over still
                // fills the block. Guarded, because the OpenAI shape reports it
                // as well as streaming it: closing it twice writes the thinking
                // twice.
                yield ReasoningEnd(
                  text: chunk.message.reasoning,
                  signature: signature,
                );
              }
              // Text that was in the completion but never streamed as a delta:
              // without it, a no-tool-call reply that arrived unstreamed would
              // end the turn with the bubble showing nothing.
              if (!textStreamed && chunk.message.text.isNotEmpty) {
                yield TextDelta(chunk.message.text);
              }
              // A model that answers with images (OpenRouter's image models).
              if (saveResource != null) {
                for (final image in chunk.message.attachments.where(
                  (a) => a.isImage,
                )) {
                  yield await saved(image);
                }
              }
              rateLimitGate?.onSuccess();
              _completion = chunk;
              if (chunk.usage != null && onUsage != null) {
                onUsage!(chunk.usage!);
              }
              // Where the next step's budget is measured from: the provider's
              // count for this request and reply, and what it covered. A reply
              // that reports nothing leaves the last count standing.
              final contextNow = _contextOf(chunk);
              if (chunk.usage case final usage?) {
                _counted = (reported: usage.contextTokens, at: contextNow.chat);
              }
              yield ContextEvent(
                contextNow,
                provider: provider,
                model: model,
                outputTokens: chunk.usage?.outputTokens,
              );
              return;
          }
        }
        if (_cancelled) return;
        // Cut for a steer read now: what was said is kept, and the steer is
        // read at the next step, so there is no completion to run.
        if (_preempted) return;
        // The stream ended without a completion: nothing was said and nothing
        // failed, which is a stall rather than a reply.
        throw client.named(
          const LlmException(
            "The provider closed the stream without a reply.",
            retryable: true,
          ),
        );
      } on LlmException catch (e) {
        // A request that produced chunks is not retried — the reply would be
        // written twice. Report it; the provider did serve it, so the gate
        // resets.
        if (produced) {
          rateLimitGate?.onSuccess();
          _queryError = (error: e, trace: null);
          return;
        }
        if (!e.retryable) {
          _queryError = (error: e, trace: null);
          return;
        }

        // 429 — coordinated cooldown. One gate across the parent and every
        // sub-agent: every 429 advances it, every retry waits it out.
        if (e.statusCode == 429 && rateLimitGate != null) {
          final gate = rateLimitGate!;
          if (gate.retryBudgetExhausted()) {
            _queryError = (error: e, trace: null);
            return;
          }
          gate.onRateLimited();
          yield RetryEvent(attempt: attempt, message: e.toString());
          await untilStopped(gate.awaitReady());
          if (_cancelled) return;
          // The wall-clock budget governs 429s; don't burn maxAttempts on them.
          attempt++;
          continue;
        }

        // Other retryables — per-agent backoff, maxAttempts unchanged.
        if (attempt >= options.maxAttempts) {
          _queryError = (error: e, trace: null);
          return;
        }
        yield RetryEvent(attempt: attempt, message: e.toString());
        await untilStopped(
          Future<void>.delayed(options.retryBackoff * (1 << (attempt - 1))),
        );
        if (_cancelled) return;
        attempt++;
      } catch (e, trace) {
        _queryError = (error: e, trace: trace);
        return;
      }
    }
  }
}
