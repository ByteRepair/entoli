import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:flutter/foundation.dart" show visibleForTesting;
import "package:file/file.dart";
import "package:uuid/uuid.dart";

import "../model/l10n/translation.dart";
import "../model/log.dart" show logFailure;
import "../model/agent_backend.dart";
import "../model/agent_definition.dart";
import "../model/agent_browser.dart";
import "../model/ask.dart";
import "../model/file_tools.dart";
import "../model/formatting.dart" show tokenCount;
import "../model/goal.dart";
import "../model/todo.dart";
import "../model/models.dart";
import "../model/permission.dart";
import "../model/plan.dart" show planInProgress, writesPlan;
import "../model/profile.dart";
import "../model/project_folder.dart";
import "../model/prompt_library.dart";
import "../model/shell.dart";
import "../model/system_notification.dart";
import "../model/tone.dart";
import "../model/work_folders.dart" show grantsNow;
import "../model/trigger_manager.dart" show TriggerRegistry;
import "../model/turn_recorder.dart";
import "../model/web_search.dart";
import "../model/app_settings.dart";
import "../model/mcp_server_editor.dart";
import "approval_gate.dart";
import "background_jobs.dart";
import "../model/background_report.dart" show ChatInbox;
import "../model/delegation.dart";
import "compact_prompt.dart" show charsPerToken, estimateTokens;
import "saved_output.dart";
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
import "tools/plan_tools.dart" show readPlan;
import "tools/registry.dart";
import "tools/tool_scopes.dart";
import "tools/skill_tool.dart" show SkillTool;
import "tools/delegation_tools.dart" show TaskTool;
import "tools/turn.dart";
import "builtin_options.dart";
import "system_prompt.dart";

/// What the spinner says while the model reads the prompt.
///
/// A percentage rather than a count of tokens, which means nothing to anyone,
/// and nothing at all where the server reported a total of zero. `cache` is left
/// out deliberately: it is why the bar starts at 80% on a second turn, and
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
/// **What it holds is what `projectionOf` would build out of `conv.jsonl`**, and
/// [forTurn] is the only exception, for the length of one turn. Nothing of the
/// machine's state rides on it: the directory a command left the shell in is a
/// field on the result, and the projection words the change from it.
class BuiltinSession {
  final List<LlmMessage> messages = [];

  bool get isFresh => messages.isEmpty;

  /// The conversation behind the system block: what [projectionOf] builds and
  /// what parity compares, the scaffolding above it being rewritten per turn.
  List<LlmMessage> get conversation =>
      messages.skipWhile((m) => m.role == LlmRole.system).toList();

  /// The skills whose words the conversation holds, sent as `/name` or loaded
  /// by the model.
  Set<String> get loadedSkills => {
    for (final message in messages) ...[
      ?message.skill,
      for (final call in message.toolCalls) ?SkillTool.loadedBy(call),
    ],
  };

  /// The ids of the log messages whose projected wording the conversation
  /// holds — the covered prefix of [coveredEntries] conversation entries,
  /// which is everything before the live tail of the turn running now. How a
  /// sync knows what the log has gained since the session was last at it:
  /// everything after these ids is either the tail to confirm or the log's
  /// new wording to append. Set by the fills that word whole histories; see
  /// `BuiltinBackend._sessionOf`.
  List<String> covered = const [];

  /// How many conversation entries [covered] worded.
  int coveredEntries = 0;

  /// The live tail: what the last turn appended beyond the covered prefix.
  List<LlmMessage> get tail => conversation.sublist(coveredEntries);

  /// The fill's bookkeeping: [messages] are the log span this conversation
  /// words, one id to a message whatever the wordings a message words.
  void coveredBy(List<Message> messages) {
    covered = [for (final message in messages) message.id];
    coveredEntries = conversation.length;
  }

  /// The covered prefix grew by [entries] wordings worded over [ids] on the
  /// log — after a sync confirmed, or appended, those entries.
  void advance(int entries, List<String> ids) {
    coveredEntries += entries;
    covered = [...covered, ...ids];
  }

  /// Put the conversation back into a session that does not have it — one
  /// rewound, resumed, or belonging to a chat opened after a restart.
  /// `project` is what builds the argument, out of what `conv.jsonl` kept.
  ///
  /// [readFiles] stays: a resume after the step limit or a stop rebuilds the
  /// session, and clearing the stamps there refused edits to files the model
  /// had read a step before. A stamp is checked against the disk anyway, so
  /// one that outlived its read answers "changed since", never a wrong yes.
  void replaceWith(Iterable<LlmMessage> conversation) {
    messages
      ..clear()
      ..addAll(conversation);
  }

  /// The files the model has read, by resolved path, as they stood when it
  /// read them: what `write` and `edit` check an existing file against. Kept
  /// for the session's life, across its turns and its rebuilds; a chat opened
  /// after a restart starts with none, and the model reads again.
  final Map<String, FileStamp> readFiles = {};

  /// Replace everything from [from] on with [turn]. How a running turn puts
  /// what it has said into the conversation: it is rebuilt from the turn's own
  /// parts after every step rather than appended to, so there is no second
  /// assembly of it to drift from what the log would rebuild.
  void replaceTurn(int from, Iterable<LlmMessage> turn) => messages
    ..removeRange(from, messages.length)
    ..addAll(turn);

  /// Run [turn] with [message] in the conversation, and take it back out when
  /// the turn ends however it ends.
  ///
  /// For the one thing a turn needs the model to see that nobody said and
  /// nothing logs — see `resume`. Left in, it would be a message no reload
  /// could rebuild, and every later turn would send a conversation the log
  /// disagrees with. By index rather than by value: the messages are freezed,
  /// so an identical one earlier in the conversation would be removed instead.
  Stream<T> forTurn<T>(LlmMessage message, Stream<T> Function() turn) async* {
    final at = messages.length;
    messages.add(message);
    try {
      yield* turn();
    } finally {
      messages.removeAt(at);
    }
  }
}

/// The body of the system prompt as the message a turn sends, so the turn and
/// the warm-up that caches it cannot build two different strings: this
/// message is the whole of what the prefill's key is over, and an argument
/// added at one site and not the other leaves a warmed prefix no chat ever
/// sends. The live turn is [BuiltinAgent._setSystemPrompt]; the cache is
/// `createLocalPrefill`.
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

/// The agent loop: ask the model, run the command it asked for, show it the
/// result, repeat until it says it is done.
///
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
    this.contextLimit,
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
    this.goalReviewer,
    Asked? asked,
  }) : asked = asked ?? Asked(),
       _largeInstructions = {...largeInstructions};

  /// What the user asked this turn for, for the classifier. The caller's to
  /// say, since it holds the log: the session holds only its projection,
  /// dressed, and a resumed turn has no prompt at all.
  final Asked asked;

  /// The chat's goal, read at each stop; null for a turn that keeps none — a
  /// sub-agent's, or a test's. The turn never writes it: what a review finds
  /// goes out as a [GoalEvent], which the room puts on the log the goal is
  /// folded from. See "Goals" in `packages/entoli_core/lib/model/AGENTS.md`.
  final GoalReader? goal;

  /// Who decides, at a stop, whether [goal] is met. Without one the goal is
  /// never reviewed and a stop ends the turn as it always did.
  final GoalReviewer? goalReviewer;

  /// Who this turn answers as: the participant's bare name the room routed
  /// the say to, or null for a sub-agent, which answers as no one in a room.
  /// The session is worded for them, and the live prompt's wording must
  /// match what a reload rebuilds, so the viewer rides the agent the way the
  /// session does.
  final String? viewer;

  /// Who this turn runs as: whose instructions the prompt carries and which
  /// of the tools [caps] leaves it is offered: the participant's or the
  /// sub-agent's file.
  final AgentDefinition agent;

  /// Marks an instruction file as first-reached in the conversation, as a
  /// nested `AGENTS.md` read above a file mid-turn is pulled in; returning
  /// true means this agent's turn is the one that records it. Held by the
  /// backend over what the turn's history names, so one conversation records
  /// a file once. Null — every sub-agent's case, having no conversation to
  /// claim against and no events that reach the room — treats every finding
  /// as new, which its own transcript is free to say.
  @override
  final bool Function(String path)? claimInstruction;

  /// The sandbox helper a test hands in, where the shell is a fake with no
  /// driver behind it. The agent reads the real one through
  /// [Shell.driverSandboxHelper]; this is the test seam for it, which is why
  /// it is nullable and the real answer wins when both exist.
  @visibleForTesting
  final SandboxHelper? sandboxHelper;

  /// What the permission pages set, merged chat over project over app by
  /// the repository, read afresh at every gated call: a rule saved while the
  /// turn runs — a banner's "always" included — covers the next call.
  final PolicyReader policy;

  @override
  final FileSystem fs;

  /// The app's own data directory — settings, secrets, chats. The one shape
  /// `add_directory` refuses outright: the data directory itself, or
  /// anything that contains it, would make the app's own data writable from
  /// inside the grant. Null only where the answer has nothing to name —
  /// a test that does not exercise the refusal — and nothing is held back then.
  @override
  final String? dataDir;

  final BuiltinSession session;

  final LlmClient client;

  @override
  final Shell shell;

  /// Whether the agent's commands run one-shot — each in a subshell that is
  /// gone when it finishes, no state carried over — rather than the chat's
  /// own persistent shell. A sub-agent's: a fan-out of workers wants
  /// concurrency, not a shell to race over. It reaches the shell at
  /// [shell.start] and the prompt at [agentSystemMessage], the two halves the
  /// model would otherwise be told different things about.
  final bool oneShot;

  /// Where an attachment's bytes come from when the turn being opened is
  /// projected. Defaulted because a sub-agent has no chat under it to read
  /// from; `BuiltinBackend` passes the store's.
  final ResourceLoader loadResource;

  /// What the user says to this turn while it runs, read between steps. Null
  /// for a sub-agent, which nobody talks to.
  final SteerInbox? steers;

  /// What this turn reads and remembers. Only the `nested` half is consulted
  /// here: the instructions block was loaded by the backend before the agent
  /// existed, and the rest of the subsystem is later work.
  @override
  final MemorySettings memory;

  /// The AGENTS.md files loaded for this chat's workspaces, already read.
  /// Empty when the gate is off or nothing was found; rendered into the
  /// second system message either way, so the cacheable body above it never
  /// changes.
  final List<InstructionFile> instructions;

  /// The memories recalled for this turn, already rendered as a block. Empty
  /// when the gate is off, nothing matched, or the store was empty. The
  /// backend queried the store before the agent existed, for the reason
  /// [instructions] was loaded there.
  final String recall;

  /// The pinned memories, in full, and the rest of the store as an index —
  /// the always-loaded half of what [recall] loads on demand. Both empty when
  /// the gate is off or the store is empty, beside [recall].
  final String pinned;
  final String index;

  /// The project's memory store the memory tools talk to, or null where they
  /// are not offered: auto-memory off, the agent-tool gate off, or a sub-agent
  /// (which runs with none of the subsystem). Null also here is what takes the
  /// tools off the list, through [offer].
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

  /// The project's workspace: the one every chat in the project shares where
  /// one is shared, the chat's own where one is not, resolved by the caller.
  /// Not the working directory: what a turn puts here is what it means other
  /// chats to find.
  @override
  final String projectWorkspace;

  /// The project's own command variables, layered over the app-level ones by
  /// the shell. The app-level ones are the shell's to read on each command,
  /// for the reason they are settings; these travel here because they were
  /// resolved where the project was, which is the backend's.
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

  /// The id of the provider [model] is reached through, said with each reply
  /// so the log records who wrote it. Null where nobody records it (a
  /// sub-agent's own transcript).
  final String? provider;

  /// How the agent handles a command before it runs, where the turn keeps a
  /// mode of its own (a sub-agent's); null reads the chat's live from
  /// [policy], so a change lands at the next call.
  final ApproveMode? approveMode;

  /// Judges a command in [ApproveMode.auto]: [classifierFor] builds the judge
  /// for the model [policy] names, which is what the backend passes, and
  /// [classifier] is a fixed one, a test's. Neither asks for every command.
  final PermissionClassifier? classifier;
  final PermissionClassifier? Function(ModelChoice model)? classifierFor;

  /// Asks the user whether a command may run. Called in [ApproveMode.ask], and
  /// in [ApproveMode.auto] when the classifier says [PermissionDecision.ask].
  final Future<ApprovalResponse> Function(ToolApproval approval) approve;

  /// Puts the model's own questions to the user. One answer per question, null
  /// where they answered nothing.
  @override
  final Future<List<String?>> Function(AskRequest request) answer;

  /// The sub-agents and sub-sessions `task`, `send_message` and
  /// `start_session` reach, and the parent a sub-agent messages. Null
  /// withholds all three.
  @override
  final Delegation? delegation;

  /// What this conversation's background work reported, which each tool
  /// result says the unheard of: a job's end, a sub-agent's answer or its
  /// word mid-run, a sub-session's reply.
  final ChatInbox? inbox;

  /// Bounds in-flight `LlmClient.stream` calls across the parent and its
  /// sub-agents and coordinates 429 backoff. Null where the agent is built
  /// directly against a raw [LlmClient] (tests); the per-agent
  /// [BuiltinOptions.maxAttempts] path then governs 429s too.
  final RateLimitGate? rateLimitGate;

  /// What this agent is offered, resolved once by the caller: the platform's
  /// facts minus a headless turn's takes and a built-in project's. Sub-agents
  /// pass the parent's `caps.unattended` — they run unattended, so they ask
  /// nothing and publish nothing. Where the platform itself
  /// cannot run something ([shell], [webSearch], a missing [delegation] or
  /// [saveArtifact]), it is dropped below even if [caps] holds it.
  final AgentCapabilities caps;

  /// Whether the project's workspace is shared between its chats. When false,
  /// the chat's own workspace is the one the prompt names, and the
  /// shared-workspace sentence is absent.
  final bool sharedWorkspace;

  /// The project this agent's turn is in, so the shell driver can resolve a
  /// per-project rootfs instance for an isolated built-in. Null for the
  /// default project and user projects.
  @override
  final String? project;

  /// The project's library, the one a reload projects with, so a `/skill`
  /// message expands to the same words live as read back.
  final PromptLibrary? library;

  /// The whole skill library, both invocation halves of it, and the skills
  /// the turn's connectors bring. The system prompt
  /// lists the model-invocable ones, the `skill` tool refuses the rest, and a
  /// sub-agent gets the same list — a skill's workflow is as much a worker's
  /// job as the parent's.
  late final List<PromptDocument> skills = [
    ...?library?.entries(CompletionKind.skill),
    for (final connector in connectors.cast<Connector>())
      ?connector.skillDocument,
  ];

  /// The room's participants, as the project's library holds them — the
  /// members an omada room's say routes to. Non-null only on an omada turn:
  /// the room contract is what names handles, and non-null is the one gate
  /// the tool list and the dispatch share. A sub-agent gets none — workers
  /// do not address the room, and no omada turn fans out.
  final List<PromptDocument>? roomParticipants;

  /// The turn may answer with `end_turn` rather than a reply: false where
  /// the say was the participant's alone to answer — one routed to them by
  /// default, nobody else having been asked — and on a resumed turn.
  final bool mayDecline;

  /// Web search and fetch. Null where none is wired, and the tools are dropped
  /// the way `bash` is when there is no shell.
  @override
  final WebSearch? webSearch;

  /// This chat's tab in the browser Settings > Agent Browser picked. Null
  /// where none is picked, and for a sub-agent: a fan-out of workers on one
  /// window would navigate each other's pages.
  @override
  final BrowserTab? browser;

  /// What beyond the app's own tools this turn may reach, when it started:
  /// the device's integrations switched on and granted, and the project's MCP
  /// servers switched on. Which of them the agent is handed is its list's.
  final List<ToolSource> connectors;

  /// The device's integrations the user could switch on, when the turn
  /// started: what `integration_enable` may ask for.
  final List<IntegrationKind> switchable;

  /// Whether the model reads images, which is what offers the browser's
  /// screenshot: one that cannot would be sent each one as nothing.
  @override
  final bool seesImages;

  /// Whether a PDF reaches the model as a document, which is what `read`
  /// answers one with.
  @override
  final bool seesPdfs;

  /// The chat's `resources/`, what the user attached and the tools saved, at
  /// the path every shell reaches it by. Read-only to the agent: a command
  /// gets it bound read-only, `write` and `edit` refuse it, `read` reads it
  /// unasked, and `attachment_save` is how a copy that can change is made.
  /// Null where the agent has none, a sub-agent.
  @override
  final String? attachmentsDir;

  /// What a command may read and must not write, every shell alike: the
  /// chat's attachments and the skills and agents directories. A guest binds and guards
  /// them; on the machine they are read-only on disk already.
  @override
  final List<String> readOnlyDirs;

  /// The mode the browser's navigation and actions are gated by, in place
  /// of [approveMode]: Settings > Agent Browser's own answer, since a turn
  /// asking at every click is no use. It is the classifier by default. The
  /// standing rules still decide first, so a denied host stays denied.
  @override
  final ApproveMode browserApprove;

  /// Who picks what `browser_upload` sends — its own scope, apart from
  /// [browserApprove], since a file leaving the machine is a different
  /// question from a click: the user can take it from the agent alone.
  final BrowserUploadPolicy browserUploads;

  /// The user's profile, appended to the system prompt as "About the user".
  /// Null means nothing is added. Rewritten every turn with the rest of the
  /// system prompt.
  final Profile? profile;

  /// How the turn words its replies, resolved with the profile. Rewritten
  /// every turn with the rest of the system prompt; a sub-agent gets the
  /// parent's, so a worker words its part the way the chat is set to.
  final Tone tone;

  /// Whether the turn numbers the web pages it drew on and lists them at the
  /// end of the reply.
  final bool citations;

  /// Publishes an artifact from a workspace path to the chat's `artifacts/`
  /// dir and returns the id. Null where the agent is a sub-agent: sub-agents run
  /// headless with no viewer surface, so the tool is dropped for them the way
  /// `ask_user` is. The closure resolves the path (with `project:` prefix
  /// support) and copies the dir; the agent just passes the args through.
  /// [entryFile] is the file inside the copied dir the viewer opens, which
  /// the store styles at publish time.
  @override
  final Future<String> Function(
    String path,
    String entryFile, {
    String? artifactId,
  })?
  saveArtifact;

  /// Asks the image model for [prompt]. Null withholds `image_generation`:
  /// the setting is off, or the agent is a sub-agent.
  @override
  final Future<List<LlmAttachment>> Function(String prompt)? generateImage;

  /// Saves bytes under the chat's `resources/` and returns the resource name.
  /// Null where nothing is shown — a sub-agent's images are dropped.
  final Future<String> Function(String filename, Uint8List bytes)? saveResource;

  /// Packages a skill drafted in the workspace and stages the `.skill` for the
  /// user to install. Null where the agent is a sub-agent: a worker does not
  /// offer skills for install. Returns the install id.
  @override
  final Future<({String installId, String name})> Function(
    String path,
    String? name,
  )?
  packageSkill;

  /// What a running command has printed, as it prints it, for the block under
  /// its label. Null where the agent is a sub-agent — a worker's commands are
  /// not watched — and null is the only thing that stops the reporting. The
  /// agent holds the stream, the callback decides what showing it is; it does
  /// not reach the session, and the pair completing is what the conversation
  /// keeps.
  final void Function(String? callId, String text)? onShellOutput;

  /// What each response cost, as the provider reported it. Turn-scoped view
  /// state rather than a record: the newest completion is the newest request's
  /// fact, and the newest request is what measures the session as it stands.
  /// Null where the provider reports nothing, which is every completion a
  /// test fakes unless it says otherwise.
  final void Function(LlmUsage usage)? onUsage;

  /// What the trigger tools run against — a registry over the app's own
  /// trigger list — or null, which withholds the trio the way a missing
  /// [delegation] withholds `task`. Null on a sub-agent: a trigger's
  /// fire sends into *this* chat, which is one a worker is not.
  @override
  final TriggerRegistry? registerTrigger;

  /// This chat's background jobs, or null, which withholds `bash`'s
  /// `background`: a sub-agent, or a shell that cannot leave a run going.
  @override
  final ChatJobs? backgroundJobs;

  /// What the customization tools write through, or null, which withholds
  /// them — as it does on a sub-agent.
  @override
  final SettingsEditor? editSettings;

  @override
  final McpServerEditor? editMcp;

  /// [caps] with the platform's facts applied where [caps] cannot know them:
  /// a tool the device cannot run is not offered even if the turn was, and a
  /// missing or exhausted [delegation] or [saveArtifact] withholds `task`
  /// and `artifact` the way [AgentCapabilities.unattended] does from the front.
  AgentCapabilities get _offered => AgentCapabilities(
    commands: caps.commands && shell.canRunCommands,
    webSearch: caps.webSearch && webSearch != null,
    ask: caps.ask,
    // A sub-agent's work is commands; with no shell it has none to do.
    task: caps.task && delegation != null && shell.canRunCommands,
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
  );

  /// What this turn is offered: the one value the tool list, the dispatch
  /// and the system prompt are all read from, so the prompt cannot advertise
  /// a tool the list does not carry. Read per step: a skill loaded mid-turn
  /// opens its tools on the next.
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

  /// What the model may call this step: worked out once at its head and read
  /// by the request, the context count and the dispatch alike.
  List<AgentTool> _tools = const [];

  /// [_tools] as the request carries them, their prose resolved.
  List<LlmTool> _definitions = const [];

  /// What [_definitions] take of the context.
  int _toolTokens = 0;

  /// Which persisted writable directories grant anything this turn, each
  /// looked up once: the policy is read at every call, and a folder does not
  /// come and go under one turn often enough to stat it per call.
  final Map<String, bool> _grantable = {};

  /// [policy] less the persisted writable directories that grant nothing
  /// here (`grantsNow`): gone from this machine, or a folder no grant may
  /// name. What the gate and the turn's context both read, so the folders
  /// the model is told are the ones the sandbox carries.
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

  /// The judge's inputs for [callId]. The plan is the chat's own and a
  /// one-shot agent does not keep it (the plan tools are not offered there),
  /// so a sub-agent's request is its task and its own calls.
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
  /// running, then the running step's up to [callId]. By id, since a step a
  /// rebuild has already put in the session is in both.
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
  /// write the plan has run: every classifier call of a turn asks, and the
  /// file moves only under a plan writer. A `bash` rewriting it is missed
  /// until the next writer, as the plan's revision count misses it.
  Future<String?> _planTask() => _planTaskHeld ??= readPlan(this).then(
    (plan) => planInProgress(plan)?.text,
    onError: (Object e) {
      logFailure("agent", "plan unreadable for the classifier", "$e");
      return null;
    },
  );
  Future<String?>? _planTaskHeld;

  /// The call last dispatched could write the plan: [_planTaskHeld] is
  /// stale once it has run.
  bool _plannedLast = false;

  /// Resolve a file-tool path through the workspaces, the guest root and the
  /// shell's home, so every call site carries the translation without
  /// spelling it out.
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

  /// [source] until the turn is stopped. A model thinking in silence sends no
  /// chunk the loop could notice a stop on, and `abort` waits for the turn to
  /// end, so the stop drops the request rather than waiting for its next word.
  Stream<T> _untilStoppedStream<T>(Stream<T> source) {
    late final StreamSubscription<T> sub;
    late final StreamSubscription<void> stop;
    late final StreamController<T> out;
    // The source's cancel is not awaited: that would wait on the request.
    void end() {
      unawaited(stop.cancel());
      unawaited(sub.cancel());
      unawaited(out.close());
    }

    out = StreamController<T>(
      onListen: () {
        sub = source.listen(out.add, onError: out.addError, onDone: end);
        stop = _stopped.future.asStream().listen((_) => end());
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

  ShellRun? _running;

  @override
  Future<ShellResult> track(LlmToolCall call, ShellRun run) async {
    _running = run;
    final report = onShellOutput;
    if (report != null) watchShellOutput(run, (text) => report(call.id, text));
    try {
      return await run.result;
    } finally {
      _running = null;
    }
  }

  /// One step's scratch: what the model call produced. Fields rather than
  /// out-parameters because an `async*` method has no return value of its own,
  /// and the turn is single-threaded.
  LlmCompletion? _completion;
  ({Object error, StackTrace? trace})? _queryError;

  /// Stop the turn. Kills whatever is running: an aborted turn that leaves a
  /// build going is not aborted, and a fan-out of sub-agents is not either.
  Future<void> cancel() async {
    _cancelled = true;
    if (!_stopped.isCompleted) _stopped.complete();
    await _running?.kill();
    await delegation?.cancel();
  }

  /// [prompt] is the message being logged for this turn, projected rather than
  /// worded here — see [projectionOf]. [mayDress] is whether it may dress as
  /// the task — the viewer's first own mail, decided by the caller against
  /// the history it holds, the decision a whole-span walk would make.
  ///
  /// [mentions] are the agents the message's `@agent` mentions name: the
  /// ones not answering are offered as delegates where there is `task`.
  Stream<AgentEvent> run(
    Message prompt, {
    List<String> mentions = const [],
    bool mayDress = false,
  }) async* {
    await _openTurn(prompt, mayDress, mentions);
    yield* _recorded(_loop)();
  }

  /// [run] without the task: the session is already holding everything the
  /// interrupted turn had done, so all this adds is the reason it is being
  /// asked again.
  ///
  /// Not even that where the session ends in a user message, which is a turn
  /// killed before the model was ever called. Telling a model it was cut off
  /// part-way when there is nothing of its own above is a contradiction, and
  /// small models are what this app is for.
  ///
  /// **The reason is this turn's**, so it goes in through [BuiltinSession.forTurn]
  /// and is gone when the turn ends — the way the system prompt is rewritten
  /// rather than added to. Nothing logs it, so a session that kept it would
  /// hold a message no reload could rebuild; see "The projection" in
  /// `packages/entoli_core/lib/model/AGENTS.md` for what that cost.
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
  /// turn half rebuilt from them as they land. A `yield` suspends the loop
  /// until its consumer takes the event, so everything a step produced is a
  /// part before the next step builds its request.
  ///
  /// Both pieces of state are the closure's rather than the agent's: a turn is
  /// what has one, and holding them on the agent would have two turns on one
  /// agent writing over each other. The boundary is read here because by now
  /// everything the turn opens with — the prompt, a resume's reason — is in
  /// place; the parts start empty because whatever came before is already in
  /// the conversation, projected.
  Stream<AgentEvent> Function() _recorded(Stream<AgentEvent> Function() turn) =>
      () async* {
        // A plan read in an earlier turn is not this one's, nor what was
        // steered into it.
        _planTaskHeld = null;
        _asked = asked;
        _stepCalls = const [];
        final said = TurnRecorder.parts();
        final from = session.messages.length;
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

        _sayWhatWasSaid = sayWhatWasSaid;
        try {
          await for (final event in turn()) {
            if (event case InstructionsReadEvent(:final files)) {
              _largeInstructions.addAll(files.where((file) => file.isLarge));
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

  /// How many times a turn is told its work is unfinished before a reply
  /// with no tool call ends it anyway: twice is room to carry on after a
  /// progress report, and not a loop against a model that means to stop.
  static const maxStopNudges = 2;

  /// What to tell a reply that ended with no tool call, where its work is not
  /// done: the first offered tool's word on what is left (see
  /// [AgentTool.beforeStop]), which says the most, or else the provider's —
  /// a reply it marked [LlmStop.unfinished].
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

  /// This turn's half of the conversation, rebuilt from what it has said. The
  /// only thing that writes to [session] during a turn, and it writes what
  /// `projectionOf` would build out of the same parts once they are on disk.
  Stream<AgentEvent> _loop() async* {
    // A scope the session opened in an earlier turn is readied again: what
    // readied it, an MCP server's connection, may have gone since.
    for (final scope in toolScopesOf(offer)) {
      if (scope.isOpen(offer)) await scope.prepare(this, offer);
    }
    for (var step = 0; step < options.stepLimit; step++) {
      if (_cancelled) break;
      // Only after a step that ran tools: before the first, the prompt has
      // just gone, and a reply that ran none ends the turn, leaving what was
      // said to be queued as a turn of its own.
      if (step > 0) yield* _steered();
      _sayWhatWasSaid();

      // One response per step, named before it starts: what streams out of it
      // is stamped with this, so the turn can be handed back to a provider a
      // response at a time.
      yield ResponseStart(const Uuid().v4());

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
      if (step == 0) {
        if (_noRoom case final why?) {
          yield ErrorEvent(why);
          break;
        }
      }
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
      if (completion == null) break;

      // A reply cut off or refused is not an answer, and its calls do not
      // run: the last of a cut-off reply's may be half its arguments. The
      // turn ends failed, so the chat offers to carry it on from the text
      // that did arrive. Not retryable: the same request meets the same
      // limit, or the same refusal.
      if (_endedShort(completion.stop) case final why?) {
        yield ErrorEvent(why);
        break;
      }

      // A reply with no tool calls is the finished answer — the text was
      // already streamed as TextDelta by _query. This is the native API
      // contract models are trained on, and works with or without a shell.
      // The exceptions are work known to be unfinished — a plan under way with
      // tasks left, or a reply the provider marked as not its answer: the
      // model is told, a bounded number of times, and stopping to ask is
      // `ask_user`'s.
      //
      // Past those, a goal: the reply is put to the reviewer, and one it
      // finds short of the goal is sent back with the reason. Each send-back
      // is a step, so the step limit bounds a run of them.
      if (completion.message.toolCalls.isEmpty) {
        final last = step >= options.stepLimit - 1;
        final left = _nudges < maxStopNudges && !last
            ? await _unfinished(completion.stop)
            : null;
        if (left != null) {
          _nudges++;
          yield _nudge(left);
          continue;
        }
        if (last) break;
        if (_activeGoal() case final asked?) {
          // The reply that stopped is in the session before the reviewer
          // reads it.
          _sayWhatWasSaid();
          yield StatusEvent(englishWords.transcript.checkingTheGoal);
          final review = await _reviewGoal(asked);
          yield const StatusEvent(null);
          if (review != null) yield review.event;
          if (review != null && review.carriesOn && !_cancelled) continue;
        }
        break;
      }

      yield* _executeAll(completion.message.toolCalls);
      _actedSinceReview = true;
      if (_cancelled || _ended) break;

      if (step == options.stepLimit - 1) {
        yield StepLimitEvent(options.stepLimit);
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
  /// before then, this turn. A review that sends back a model that did
  /// nothing since the last one is a stall.
  bool _actedSinceReview = false;

  /// Reviews in a row this turn that sent back a model that had done nothing
  /// since the last. Per turn: a stall is a model talking instead of acting,
  /// which is a thing one turn does.
  int _stalls = 0;

  /// The chat's goal, where it is one to review: there is a reviewer, and the
  /// goal is active.
  ChatGoal? _activeGoal() => goalReviewer == null ? null : _standingGoal();

  /// The chat's goal while it is active, reviewed or not: what the classifier
  /// is told the turn is working towards.
  ChatGoal? _standingGoal() => switch (goal?.call()) {
    final asked? when asked.isActive => asked,
    _ => null,
  };

  /// The stop just made, put to the reviewer against [asked]. Met or blocked
  /// ends the goal's run and the turn; short of it the turn carries on with
  /// the reviewer's reason as a `<system-notification>` — until the step
  /// limit ends the turn, or the stalls run out, which pauses the goal. What
  /// moves the goal is said as a [GoalEvent]; null says nothing and ends the
  /// turn.
  ///
  /// The goal is read again after the review: the user may have paused,
  /// cleared or replaced it while the reviewer read, and what they did then
  /// stands over what the reviewer found.
  Future<({AgentEvent event, bool carriesOn})?> _reviewGoal(
    ChatGoal asked,
  ) async {
    final verdict = await untilStopped(
      goalReviewer!.review(asked.objective, session.messages),
    );
    if (verdict == null || _cancelled) return null;
    final current = _activeGoal();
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

  Future<void> _openTurn(
    Message prompt,
    bool mayDress,
    List<String> mentions,
  ) async {
    await _setSystemPrompt(mentions);
    // The wording the live turn sends is the wording a reload rebuilds: both
    // call the projection, and the dress decision — may this message dress —
    // is the caller's, computed against the history it holds: the viewer's
    // first own mail dresses, and a whole-span walk decides the same first;
    // see "The room and its participants".
    session.messages.addAll(
      await projectionOf(
        [prompt],
        first: mayDress,
        viewer: viewer,
        load: loadResource,
        resourcesDir: attachmentsDir,
        library: library,
      ),
    );
  }

  /// The system prompt is rewritten every turn rather than once, so an
  /// `@agent` mention applies to the turn that used it whether or not the
  /// session is new — and so a resumed turn runs under the prompt the turn it
  /// is continuing ran under.
  ///
  /// Two messages, not one: the body is the same string for every chat on this
  /// device and the workspace is not, so splitting them leaves the body a
  /// prefix two chats share to the byte — which is what the warm-up warms and
  /// what a restore can find. See [turnPrompt]. Two only as far as the KV keys:
  /// a chat template renders one system block, so `mergeLeadingSystem` joins
  /// them on the way out.
  ///
  /// The folders the policy grants are read here, once per turn: a work
  /// folder added between turns is named in the next, and none is named
  /// where the gate confines nothing — no sandbox here, or the switch off —
  /// since there is nothing for the model to stay inside. The project folder
  /// is named apart from them whether or not the gate confines, since it
  /// says where the work is, not only what may be written.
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
    // A participant is told its handle whatever its file says. A mention of
    // an agent not in the room is one to delegate to, so only where there is
    // `task` to delegate with — an Omada room holds every agent, and drops
    // `task` with it. A sub-agent answers as no one, under its file alone.
    final viewer = this.viewer;
    final turn = turnPrompt(
      workspace: workspace,
      projectWorkspace: projectWorkspace,
      agentPrompt: viewer == null
          ? (agent.instructions.isEmpty ? null : agent.instructions)
          : participantInstructions(viewer, agent.instructions),
      delegates: TaskTool(offer).handed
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
      if (turn.isNotEmpty) LlmMessage(role: LlmRole.system, text: turn),
    ];
    final replacing = session.messages
        .takeWhile((m) => m.role == LlmRole.system)
        .length;
    session.messages.replaceRange(0, replacing, head);
  }

  /// Every call the model made gets an answer, including the ones we never ran:
  /// a provider that sees a tool call with no result rejects the next turn —
  /// and a call to a tool this turn was not offered is answered as one that
  /// does not exist.
  ///
  /// A batched tool's calls — `task`'s, which the deep-research prompt fans
  /// out up to 75 at once — run together once every other call has, in
  /// order, so a `bash` before a `task` is done first and a `bash` after
  /// waits for the fan-out. The session messages are answered in the calls' original
  /// order regardless, so the tool results pair up.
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
      if (_cancelled) {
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
  /// in the chat's workspace, its path on the result: a fact the projection
  /// words as a preview and the path, so a reload words what the live turn
  /// did. One place for every tool, the way Claude Code persists in its
  /// tool-result layer rather than in each tool. See "Tools".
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

  /// [event] with what its result should also say carried on it — the
  /// workspace variable its call's path named, where it succeeded, and what
  /// the background work reported since the last call: on the result, so a
  /// reload words it the same.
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

  /// How many tokens this chat may hold: where it compacts, or the model's
  /// whole window where it does not. Null is no limit known.
  final int? contextLimit;

  int get _systemTokens => estimateTokens(
    session.messages.takeWhile((m) => m.role == LlmRole.system).toList(),
  );

  /// Why the instruction files leave the conversation no room in this model,
  /// or null where they do not. Compacting cannot help, since they are sent
  /// whole on every request: it would only run again after every turn. Files
  /// that would fit but for a system prompt and tools that fill the model by
  /// themselves are not to blame.
  String? get _noRoom {
    final limit = contextLimit;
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

  /// What the request [completion] answered held, its reply counted in the
  /// chat so the estimate covers what the provider's count does.
  ContextUsage _contextOf(LlmCompletion completion) {
    return ContextUsage(
      system: _systemTokens - _profileTokens - _instructionTokens,
      tools: _toolTokens,
      profile: _profileTokens,
      instructions: _instructionTokens,
      largeInstructions: [..._largeInstructions],
      chat: estimateTokens([...session.conversation, completion.message]),
      reported: completion.usage?.contextTokens,
    );
  }

  /// Stream one model call, turning its chunks into events and leaving what it
  /// produced in [_completion] or [_queryError].
  ///
  /// A request that fails before it produced anything is tried again; one that
  /// fails halfway is reported, because retrying it would write the reply twice.
  ///
  /// A 429 takes a different path when a [rateLimitGate] is present: instead of
  /// the per-agent backoff below, every 429 advances the shared cooldown and
  /// every retry waits it out together — so a fan-out of sub-agents pauses as
  /// one rather than each-retry-into the same limit. 429 retries are bounded by
  /// the gate's wall-clock budget, not [BuiltinOptions.maxAttempts]; other
  /// retryables (503, connection drops) keep the per-agent path.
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
      // starts. On a hosted provider it is the whole of what can be known until
      // the first token; on a local one it is replaced by real progress within
      // a second.
      yield StatusEvent(englishWords.transcript.thinking);

      try {
        await for (final chunk in _untilStoppedStream(
          client.stream(
            session.messages,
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
              // the prompt — so this never fires on a hosted provider and never
              // after the first token.
              //
              // Held and compared rather than forwarded: the server sends one
              // per batch, and the chat page rebuilds on every state change. A
              // percentage that has not moved is a redraw of the whole message
              // list for a row that would come out identical.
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
                // *as well as* streaming it: closing the block a second time
                // writes the thinking twice, into the chat and into what goes
                // back to the provider.
                yield ReasoningEnd(
                  text: chunk.message.reasoning,
                  signature: signature,
                );
              }
              // Text that was in the completion but never streamed as a delta —
              // the fake client does this, and a provider may too. Without it,
              // a no-tool-call reply that arrived unstreamed would end the turn
              // with the bubble showing nothing.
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
              yield ContextEvent(
                _contextOf(chunk),
                provider: provider,
                model: model,
                outputTokens: chunk.usage?.outputTokens,
              );
              return;
          }
        }
        if (_cancelled) return;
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
