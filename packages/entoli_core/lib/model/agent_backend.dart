import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable;

import "app_settings.dart" show AppSettings, ImageQuality, ReasoningEffort;
import "ask.dart";
import "background_report.dart" show ChatInbox;
import "shell_job.dart";
import "builtin_project.dart";
import "chat_log.dart";
import "goal.dart";
import "model_capability.dart";
import "models.dart";
import "permission.dart";
import "provider_usage.dart";
import "sandbox_grant.dart";
import "profile.dart";
import "project_folder.dart" show ProjectFolder;
import "sub_agent_log.dart";
import "conversation_ref.dart";
import "tone.dart";
export "conversation_ref.dart";
export "sub_agent_log.dart" show SubAgentFeed, SubAgentAppend;

/// Streamed events from an agent turn. The UI renders these as they arrive.
sealed class AgentEvent {
  const AgentEvent();
}

/// The model is about to answer. A turn is several responses — think, call a
/// tool, look at the result, think again — and every part produced from here
/// until the next one belongs to this one. See [MessagePart] for why they have
/// to be kept together.
class ResponseStart extends AgentEvent {
  const ResponseStart(this.id);
  final String id;
}

class TextDelta extends AgentEvent {
  const TextDelta(this.text);
  final String text;
}

/// A chunk of the model's thinking. Apart from [TextDelta] because it is not
/// the reply — it belongs behind the turn's "Thought for..." label.
class ReasoningDelta extends AgentEvent {
  const ReasoningDelta(this.text);
  final String text;
}

/// The thinking block is closed. [text] is the whole of it: a provider that
/// streams no deltas still sends it here, so it is what the block ends up
/// holding.
class ReasoningEnd extends AgentEvent {
  const ReasoningEnd({this.text, this.duration, this.signature});
  final String? text;
  final Duration? duration;

  /// Anthropic's signature for the block, where the provider sent one. See
  /// [ReasoningPart.signature] for why it is kept.
  final String? signature;
}

class ToolCallEvent extends AgentEvent {
  const ToolCallEvent(this.call);
  final ToolCall call;
}

class ToolResultEvent extends AgentEvent {
  const ToolResultEvent(this.result);
  final ToolResult result;
}

/// Instruction files were read into the model's context for the first time in
/// this conversation — the turn's up-front `AGENTS.md` load, or a nested file
/// a `read` pulled in. Persisted as an [InstructionsPart] rather than
/// turn-scoped view state: the read is a fact about the conversation, and a
/// reloaded chat redraws the label it makes. Emitted only for files the
/// history does not already record, so one conversation labels a file once.
/// [notices] carries the files the budget could not send whole on the same
/// first reach, so the label can warn about them.
class InstructionsReadEvent extends AgentEvent {
  const InstructionsReadEvent(this.files, {this.notices = const []});
  final List<InstructionRef> files;
  final List<InstructionNotice> notices;
}

/// A command the user ran themselves finished — the whole of a `!` turn, which
/// never reaches a model. Carries the part rather than the command and its
/// outcome separately, since the two are one thing that happened and the
/// recorder has nothing of its own to add to them.
class ShellRunEvent extends AgentEvent {
  const ShellRunEvent(this.run);
  final ShellRunPart run;
}

/// What a running command has printed, as it prints it. Turn-scoped view state
/// like [StatusEvent]: the call/result pair is what `conv.jsonl` keeps, and the
/// final output is what that result carries — nothing here is persisted, and a
/// reloaded chat has no trace of it. The text is the tail of what has printed,
/// not the whole, and whitespace-only tails are not worth reporting.
///
/// [callId] is the `bash` call the output belongs to, null where the command
/// is the user's own `!` turn. Nothing routes on it today — one watched run
/// per chat, the block trailing on the waiting message — but the callback the
/// agent is handed knows it, and a second watched run would need it.
class ShellOutputEvent extends AgentEvent {
  const ShellOutputEvent({this.callId, required this.text});
  final String? callId;
  final String text;
}

/// What a request held, once its reply is in, and who answered it. The newest
/// of a turn is the one its close writes; see [Message.context].
class ContextEvent extends AgentEvent {
  const ContextEvent(
    this.usage, {
    this.provider,
    this.model,
    this.outputTokens,
  });
  final ContextUsage usage;

  /// The provider's id and the model that wrote the reply; see
  /// [Message.provider].
  final String? provider;
  final String? model;

  /// What the reply cost to write, where the provider said; see
  /// [Message.outputTokens].
  final int? outputTokens;
}

/// An HTML artifact was rendered and saved. Persisted as a [MessagePart] rather
/// than turn-scoped view state: the artifact is durable, and a reloaded chat
/// has to redraw the label and re-open it. The tool call/result pair that
/// produced it is what the conversation keeps, and this is the one extra part
/// that carries the artifact identity.
class ArtifactEvent extends AgentEvent {
  const ArtifactEvent({
    required this.artifactId,
    required this.entryFile,
    required this.title,
  });
  final String artifactId;
  final String entryFile;
  final String title;
}

/// The agent asking the user to switch an integration on; recorded as the
/// reply's [IntegrationRequestPart].
class IntegrationRequestEvent extends AgentEvent {
  const IntegrationRequestEvent(this.part);
  final IntegrationRequestPart part;
}

/// An image the model made, already saved under the chat's `resources/`.
/// Recorded as the reply's own [FilePart], so it is drawn where it was made.
class ImageEvent extends AgentEvent {
  const ImageEvent(this.part);
  final FilePart part;
}

/// A skill was drafted in the workspace and packaged for the user to install.
/// Persisted as a [MessagePart] like [ArtifactEvent], so a reloaded chat redraws
/// the install card. The `.skill` package is staged under the chat's directory,
/// so it is deleted with the chat.
class SkillInstallEvent extends AgentEvent {
  const SkillInstallEvent({required this.installId, required this.title});
  final String installId;
  final String title;
}

class ApprovalRequestEvent extends AgentEvent {
  const ApprovalRequestEvent(this.approval);
  final ToolApproval approval;
}

/// The agent has put questions to the user and is waiting on them. The composer
/// gives way to them until they are answered.
class QuestionRequestEvent extends AgentEvent {
  const QuestionRequestEvent(this.request);
  final AskRequest request;
}

class DoneEvent extends AgentEvent {
  const DoneEvent({this.aborted = false});

  /// The turn was cancelled rather than run out. It rides on the event so that
  /// every route to [AgentBackend.abort] records the same thing — the caller is
  /// no longer the only one who knows, which it was while the composer's stop
  /// button was the only route.
  final bool aborted;
}

/// The tool that spawns a sub-agent: the chat draws its calls as the
/// sub-agent's drawer.
const taskToolName = "task";

/// The tool that carries on a sub-agent or a sub-session: the chat draws a
/// call to a sub-agent as that sub-agent's drawer too.
const sendMessageToolName = "send_message";

/// The tool that starts a sub-session: a chat of its own, nested under this
/// one in the sidebar.
const startSessionToolName = "start_session";

/// The tool that stops a sub-agent or a sub-session at work.
const stopToolName = "stop";

/// What the turn is doing right now, for the row the spinner is on. Null means
/// it is no longer worth saying — the reply has started, and the caret says the
/// rest.
///
/// Turn-scoped view state like [RetryEvent]: nothing here is persisted, and a
/// conversation read back off disk has no trace of it. It exists because a
/// spinner on its own cannot be told apart from a hang, and on a model running
/// on the device that wait is minutes rather than seconds.
///
/// [label] is already worded for the reader ("Reading the prompt · 43%"): what
/// is worth saying differs per provider and per tool, and the loop is the only
/// thing that knows which it is waiting on.
class StatusEvent extends AgentEvent {
  const StatusEvent(this.label);

  final String? label;
}

/// An attempt failed and is being retried. The turn is still alive, so this is
/// a status, not an outcome — but it is the first sign of trouble.
class RetryEvent extends AgentEvent {
  const RetryEvent({required this.attempt, required this.message});
  final int attempt;
  final String message;
}

class ErrorEvent extends AgentEvent {
  const ErrorEvent(this.message, {this.retryable = false, this.trace});
  final String message;

  /// The stack of an exception a catch-all caught; see [ErrorPart.trace].
  final String? trace;

  /// Whether carrying the turn on could plausibly succeed — a connection that
  /// dropped, a provider that hiccuped — as opposed to one nothing retries
  /// out of: a rejected key, a bad request, no model selected. What the
  /// controller's automatic retry rounds ask before re-entering [resume].
  final bool retryable;
}

/// A message the user sent while the turn ran, taken into it at a step
/// boundary: recorded as a [SteerPart] of the reply, and worded for the model
/// as a user message after the results it arrived behind.
class SteerEvent extends AgentEvent {
  const SteerEvent(this.message);
  final Message message;
}

/// What the user has said to a running turn and the turn has not read yet.
/// The room offers; the agent takes at its next step boundary; whatever is
/// left when the turn ends is the room's to queue. See "Steering a turn" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
class SteerInbox {
  final List<Message> _pending = [];
  bool _closed = false;

  /// False once the turn is over, when the say has to be queued instead.
  bool offer(Message message) {
    if (_closed) return false;
    _pending.add(message);
    return true;
  }

  /// What the turn has not read yet.
  List<Message> get pending => List.unmodifiable(_pending);

  /// Takes [id] back where the turn has not read it yet.
  Message? withdraw(String id) {
    final at = _pending.indexWhere((m) => m.id == id);
    return at < 0 ? null : _pending.removeAt(at);
  }

  List<Message> take() {
    final taken = List.of(_pending);
    _pending.clear();
    return taken;
  }

  /// No more offers; what was never read comes back.
  List<Message> close() {
    _closed = true;
    return take();
  }
}

/// The turn's review moved the chat's goal: met, blocked, or paused for a
/// model that kept stopping without doing anything. Not a part: the room
/// writes it to the log as a `goal` record after the reply, which is what
/// the goal is folded from. See "Goals" in `packages/entoli_core/lib/model/AGENTS.md`.
class GoalEvent extends AgentEvent {
  const GoalEvent(this.change, this.objective, {this.reason});
  final GoalChange change;
  final String objective;
  final String? reason;
}

/// The agent ran out of steps without finishing. Not an [ErrorEvent]: the turn
/// gave up because it hit the step limit, not because something broke, so no
/// [ErrorPart] is added to the message. The turn still ends as
/// [TurnEnd.stepLimit], which is resumable — the Continue bar offers to carry
/// on.
class StepLimitEvent extends AgentEvent {
  const StepLimitEvent(this.limit);
  final int limit;
}

/// A non-error notice the turn wants the UI to show — auto mode pausing, for
/// instance. Turn-scoped like [RetryEvent]: it is view state, not a message
/// part, so it is not persisted.
class InfoEvent extends AgentEvent {
  const InfoEvent(this.message);
  final String message;
}

/// What a turn may read and remember, resolved once by `ChatRepository` from
/// the app's gates over which project's store answers. [off] is the value
/// while the subsystem is closed, which is the shipped default: a turn then
/// carries no store and the agent never touches a memory directory. The
/// AGENTS.md files a turn reads are not here: they are read whether or not
/// the subsystem runs.
class MemorySettings {
  /// Whether `@path` references inside an AGENTS.md are expanded into extra
  /// files.
  final bool imports;

  /// Whether reading a file pulls in the AGENTS.md of each directory above it.
  final bool nested;

  /// The glob patterns a file's path must not name for an AGENTS.md of its to
  /// be read; empty reads everything.
  final List<String> excludes;

  /// Whether the auto-memory subsystem runs at all.
  final bool autoMemory;

  /// Whether relevant memories are recalled into each turn. A sub-gate of
  /// [autoMemory], on by default.
  final bool recall;

  /// Whether a background model writes memories from a turn after it ends.
  /// A sub-gate of [autoMemory], on by default, inert beside it until [bgModel]
  /// is picked.
  final bool extract;

  /// Whether the agent is offered the memory tools. A sub-gate of [autoMemory],
  /// on by default.
  final bool agentTool;

  /// The effective store, or null when [autoMemory] is off. Which project's
  /// it is — the chat's own or the default's — was resolved before this.
  final String? memoryDir;

  /// The background model that writes memories (extraction, consolidation).
  /// Both halves or neither; null is the feature inert until one is picked.
  final String? bgModel;
  final String? bgProvider;

  const MemorySettings({
    this.imports = true,
    this.nested = true,
    this.excludes = const [],
    this.autoMemory = false,
    this.recall = true,
    this.extract = true,
    this.agentTool = true,
    this.memoryDir,
    this.bgModel,
    this.bgProvider,
  });

  static const off = MemorySettings();
}

/// What a background write to the memories says after the turn that earned
/// it — the "kept a note" line. The turn's own event stream is closed by then,
/// so this is the half of it the stream cannot carry.
class MemoryNote {
  const MemoryNote(this.chatId, this.kept);

  final String chatId;

  /// How many memories were kept.
  final int kept;
}

/// The one-shot side of the backend: the notes are added as they land and a
/// page listens for the ones its chat is about.
class MemoryNotes {
  final StreamController<MemoryNote> _controller =
      StreamController<MemoryNote>.broadcast();

  Stream<MemoryNote> get notes => _controller.stream;

  void add(MemoryNote note) {
    if (!_controller.isClosed) _controller.add(note);
  }

  Future<void> close() => _controller.close();
}

/// Everything a turn runs under, resolved once by `ChatRepository` from the
/// chat's `meta.json` over the app's `settings.json`. One value because every
/// way of starting a turn takes all of it, and a forwarding site that drops one
/// field is silent.
class TurnSettings {
  /// What this turn reads and remembers.
  final MemorySettings memory;

  /// Only ever a matched pair: the registry keys clients by provider id.
  final String? model;
  final String? provider;

  /// Which project's files the turn works in. Null is the default one.
  final String? project;

  /// The chat that started this one as a sub-session, which it may message;
  /// null for a chat of the user's own.
  final String? parentChat;

  /// A mode this turn keeps whatever the chat is set to; null reads the
  /// chat's from [policy] at every call, so a change lands mid-turn.
  final ApproveMode? approveMode;

  /// The model behind `image_generation`. Null provider means the tool is off.
  final String? imageProvider;
  final String? imageModel;
  final ImageQuality imageQuality;

  /// How long the model thinks, sent only where it reasons. The chat's answer
  /// over the app's.
  final ReasoningEffort reasoningEffort;

  final Profile? profile;

  /// How this turn's replies are worded. The project's answer over the app's;
  /// [Tone.none] adds nothing to the prompt.
  final Tone tone;

  /// Whether this turn numbers the web pages it drew on and lists them at the
  /// end of the reply. The project's answer over the app's.
  final bool citations;

  /// Whether this turn credits Entoli in the commits its coding skill makes.
  /// The app's alone: a project has no answer for it.
  final bool madeUsingEntoli;

  /// Whether the project's workspace is shared between its chats. When false,
  /// the chat's own workspace is also the `HOME` of its commands, a `project:`
  /// path resolves inside it, and the prompt says nothing of a shared one.
  final bool sharedWorkspace;

  /// What this turn is not offered. The project's takesaways, plus `ask` and
  /// `task` on a turn nobody is watching: an `ask_user` parks it on a
  /// completer nobody will complete — there is no timeout behind that wait
  /// anywhere — and a `task` fan-out can do the same through a sub-agent.
  final Set<AgentCapability> disabled;

  /// The instruction text the app ships for this turn's project, where its
  /// spec has one. Where set it is the turn's instructions in full: no
  /// AGENTS.md file is read, and the nested walk on a file read is off.
  final String? bundledInstructions;

  /// Where [bundledInstructions] is set, whether the user's instruction files
  /// are also read on top of the bundled note. False keeps the note as the
  /// whole instructions; true reads the global and project AGENTS.md after it,
  /// so the user's rules win on conflict. Has no effect where there is no
  /// bundled note — a user's project reads its files regardless.
  final bool includesUserInstructions;

  /// The project's own command variables, layered over the app-level ones by
  /// the shell. Empty where the project sets none; the app-level ones are the
  /// shell's to read on each command, for the reason they are settings.
  final Map<String, String> environment;

  /// The project's own folder, where its work is; never inherited. Its
  /// grant is [policy]'s.
  final ProjectFolder? projectFolder;

  /// Whether Omada runs in this turn's project: the room holds the whole
  /// library rather than Athena alone. Gates the roster tool and `end_turn`,
  /// and keeps mentions from being delegations, every agent being in the
  /// room.
  final bool omada;

  /// How many model calls this turn may make before it stops. The app's own
  /// answer for the level that resolved the turn — a project's own, else the
  /// app default, else the backend's. The backend's [BuiltinOptions.stepLimit]
  /// is the floor this can only name a value for, not widen.
  final int? turnMaxSteps;

  /// The user's Maximum response length, and whether it caps every reply
  /// rather than standing in for a model whose own limit is unknown. The
  /// backend puts it beside the model's own limit for the client to read.
  final int responseLength;
  final bool capResponseLength;

  /// What the permission pages set, read whenever the gate asks rather than
  /// copied here: a rule saved mid-turn applies to the next call.
  final PolicyReader policy;

  /// The chat's goal, read at every stop rather than copied here, so a pause
  /// or a clear mid-turn lands before the next review. The room's, which
  /// holds the log the goal is folded from; null is a turn with no room
  /// behind it — a compaction's, a test's.
  final GoalReader? goal;

  const TurnSettings({
    this.memory = MemorySettings.off,
    this.model,
    this.provider,
    this.project,
    this.parentChat,
    this.approveMode,
    this.imageProvider,
    this.imageModel,
    this.imageQuality = ImageQuality.auto,
    this.reasoningEffort = ReasoningEffort.auto,
    this.profile,
    this.sharedWorkspace = true,
    this.disabled = const {},
    this.bundledInstructions,
    this.includesUserInstructions = false,
    this.environment = const {},
    this.projectFolder,
    this.omada = false,
    this.turnMaxSteps,
    this.responseLength = AppSettings.defaultResponseLength,
    this.capResponseLength = false,
    this.tone = Tone.none,
    this.citations = false,
    this.madeUsingEntoli = AppSettings.defaultMadeUsingEntoli,
    this.policy = noPolicy,
    this.goal,
  });
}

/// Reads one chat's [StandingPermissions] as the settings say now.
typedef PolicyReader = Future<StandingPermissions> Function();

/// No rules, no extra folders, the sandbox on: what a test or a turn with no
/// repository behind it runs under.
Future<StandingPermissions> noPolicy() async => const StandingPermissions();

/// What the permission pages set, merged over the chat, project and app tiers.
/// Policy only: the terminal environment enforces the sandbox half or says it
/// does not (see `Confinement`).
class StandingPermissions {
  const StandingPermissions({
    this.permissions = const [],
    this.writableDirs = const [],
    this.sandboxed = true,
    this.grants = const {...SandboxGrant.values},
    this.approveMode = ApproveMode.ask,
    this.classifier = (providerId: null, modelId: null),
  });

  /// These, with [permissions] and [writableDirs] in place of their own.
  StandingPermissions copyWith({
    List<PermissionRule>? permissions,
    List<String>? writableDirs,
  }) => StandingPermissions(
    permissions: permissions ?? this.permissions,
    writableDirs: writableDirs ?? this.writableDirs,
    sandboxed: sandboxed,
    grants: grants,
    approveMode: approveMode,
    classifier: classifier,
  );

  /// The rules, merged chat first, then project, then app — consulted before
  /// the classifier and the banner in every mode.
  final List<PermissionRule> permissions;

  /// Directories sandboxed commands may additionally write to, beside the
  /// workspace: the tiers' writableDirs.
  final List<String> writableDirs;

  /// Whether commands run under Landlock.
  final bool sandboxed;

  /// The folders granted beside the workspaces that nobody named, those the
  /// user left on.
  final Set<SandboxGrant> grants;

  /// How a call the rules leave uncovered is decided: the chat's mode over
  /// the app's.
  final ApproveMode approveMode;

  /// The model that judges a call in auto mode, read with [approveMode] so a
  /// model picked mid-turn judges the next call. No provider asks for every
  /// call.
  final ModelChoice classifier;
}

/// What runs a turn, and the app's one route to a provider. `BuiltinBackend`
/// is the implementation; this exists as a seam so the UI and the repository
/// can be tested without one.
abstract class AgentBackend {
  /// A chat with an id and nothing else: its directories and its session are
  /// made when it is first used, so one that is never used costs nothing.
  Future<Chat> createChat({String? title});

  /// The chats with a turn running, a sub-agent's counting as its chat's, as
  /// it changes: a chat is in it from
  /// [sendPrompt] or [resumeTurn] until that turn's event stream has closed,
  /// which is later than the agent stopping — the caller is still writing the
  /// turn's last records. Ids rather than a count, because its readers act on
  /// each turn rather than on how many there are, and they do not all act the
  /// same way: `TurnKeepAlive` aborts, `interruptLiveTurns` interrupts.
  ValueListenable<Set<String>> get runningTurns;

  /// How many sub-agents work at once, of one fan-out or in the background.
  int get subAgentsAtOnce;

  /// What the background memory writes land as: a note per chat, after the
  /// turn that earned it. A backend with no memory writes simply never adds
  /// one, and a page that is not interested never listens.
  Stream<MemoryNote> get memoryNotes;

  /// The running sub-agents' transcripts, as they are written. See
  /// [SubAgentFeed].
  SubAgentFeed get subAgents;

  /// [chatId]'s background jobs. See [ShellJob].
  ChatShellJobs jobsOf(String chatId);

  /// What [conversation]'s background work has reported and its agent has
  /// yet to hear.
  ChatInbox inboxOf(ConversationRef conversation);

  /// Read back what [chatId]'s conversations had unheard when the app last
  /// went, before a room asks after it.
  Future<void> restoreInboxes(String chatId);

  /// What the chat's model last reported a request cost, in context tokens —
  /// the auto-compact threshold's input. Null where nothing has reported:
  /// no turn yet, a provider that says nothing, or the chat gone from the
  /// backend. The newest completion is the newest request's fact, which is
  /// the one that measures the session as it stands.
  int? usageFor(String chatId) => null;

  /// The window [choice] runs in, as the model catalog knows it, among the
  /// endpoints a turn would reach — a null model being the provider's
  /// default. Null where nothing is known, which is the app-wide guess's
  /// business at the caller.
  int? contextWindowOf(ModelChoice choice) => null;

  /// How much of each allowance the configured provider [providerId] has
  /// spent, where it says. Nothing where it cannot, which is most of them.
  Future<List<ProviderUsage>> providerUsage(String providerId) async =>
      const [];

  /// One question, answered in one call: no tools, no session, nothing kept.
  /// A model of null resolves to the provider's light default — the title
  /// model is set as a provider without naming one. Null when the provider is
  /// not configured or says nothing — the caller wants a convenience, and
  /// there is no turn to report a failure on.
  Future<String?> ask(
    String prompt, {
    required String? model,
    required String? provider,
  });

  /// Summarize [history] so the model can carry on from less of it. One call,
  /// no tools, no session — [ask] with the conversation in front of it.
  ///
  /// [compactions] say where the conversation is already summarized; the last
  /// marker's summary is what the new one merges into, so re-compacting never
  /// loses what the previous one kept. [instructions] are the user's own focus
  /// for the summary, from `/compact <instructions>`; null is the plain one.
  ///
  /// Returns the marker's shape — boundary and summary — to append, or why
  /// there is none: a provider that is not configured, a turn already
  /// running, a conversation the ladder could not bring under the budget, a
  /// summarizer that failed. The reason is the user's to read, in red where
  /// the marker would have been, as well as the log's.
  /// [viewer] is who reads the summary: the chat's Athena, or the agent a
  /// sub-agent runs as.
  Future<CompactOutcome> compact(
    ConversationRef conversation, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    required TurnSettings settings,
    required String? instructions,
    required String viewer,
  });

  /// Send a user prompt; stream events until the turn completes.
  ///
  /// [history] is what was said before this prompt. It travels with the prompt
  /// rather than being handed over first: a session lives in memory for as long
  /// as the app does, so a chat opened after a restart has none, and a separate
  /// call to fill one is a call a caller can forget — leaving a model that has
  /// seen nothing of the chat to answer it fluently. Read only where the
  /// session is empty.
  ///
  /// [compactions] say where [history] is summarized. They ride beside it
  /// rather than in it, for the same reason: a marker is not a message, and
  /// folding one into the list would put words in the conversation nobody
  /// said. The projection applies the newest whose boundary the history holds.
  ///
  /// [prompt] is the message being logged for this turn, not the text of it —
  /// what the model is shown of a user turn is the whole message, attachments
  /// named rather than passed. See "The projection" in `packages/entoli_core/lib/model/AGENTS.md`.
  ///
  /// [participant] answers it, under their own file and in a session of
  /// their own. [mayDecline] offers it `end_turn`, in a room that has one —
  /// never where the say was the participant's alone to answer. [steers] is
  /// what the user says to the turn while it runs, read at each step
  /// boundary.
  ///
  /// [conversation] is the chat's own, or a sub-agent's inside it: the same
  /// turn under a sub-agent's rules — unattended, one-shot commands, and
  /// delegation only to the depth the options allow.
  Stream<AgentEvent> sendPrompt(
    ConversationRef conversation,
    Message prompt, {
    required String participant,
    bool mayDecline,
    List<Message> history,
    List<ConversationCompaction> compactions,
    TurnSettings settings,
    SteerInbox? steers,
  });

  /// Carry on the turn [history] ends in. No prompt, because there is no new
  /// thing to say: the model is handed back what it had already done. Unlike
  /// [sendPrompt] this rebuilds the session from [history] whether or not one
  /// is already held.
  Stream<AgentEvent> resumeTurn(
    ConversationRef conversation, {
    required String participant,
    List<Message> history,
    List<ConversationCompaction> compactions,
    TurnSettings settings,
    SteerInbox? steers,
  });

  /// Drop the chat's live sessions: the conversation they hold is no longer
  /// the one being read. Each participant's next turn fills afresh from the
  /// history it is sent with.
  Future<void> resetSession(ConversationRef conversation);

  /// Release everything this backend holds. Called when the app exits.
  Future<void> shutdown();

  /// Stop [conversation]'s turns. A sub-agent's are its own: stopping the
  /// chat stops those its turn waits on through the agent, not through here.
  Future<void> abort(ConversationRef conversation);

  /// Stop every turn in [chatId]: its own and every sub-agent's.
  Future<void> abortChat(String chatId);

  Future<void> respondApproval(
    String chatId,
    String approvalId,
    ApprovalResponse response,
  );

  /// Answer the questions of [requestId]: one entry per question, in the order
  /// they were asked, null where the user answered nothing.
  Future<void> respondQuestions(
    String chatId,
    String requestId,
    List<String?> answers,
  );

  /// Release resources for a chat (keeps on-disk data).
  Future<void> disposeChat(String chatId);

  /// End the chat's persistent shell in [project]'s workspace, where the
  /// shell runs one: the chat is leaving that project, and its shell is
  /// standing in the directory that moves out from under it. The chat's
  /// session and running turn are kept — a move is not a delete.
  void closeChatShell(String chatId, {required String? project});

  Future<List<ModelOption>> models();

  /// [ref] as a [T], ready to run, where a provider serves one: voice mode's
  /// models, on the device or a provider's.
  T? resolveModel<T extends Model>(ModelRef ref);
}

/// What a compaction came back with: the marker to land, or why there is
/// none. A failure is a sentence for the user — the chat draws it in red —
/// so it says what happened, not what threw.
sealed class CompactOutcome {
  const CompactOutcome();
}

/// The marker a compaction produced, for the log to land.
final class Compacted extends CompactOutcome {
  const Compacted(this.marker);
  final ConversationCompaction marker;
}

/// No marker, and the reason.
final class NotCompacted extends CompactOutcome {
  const NotCompacted(this.reason);
  final String reason;
}
