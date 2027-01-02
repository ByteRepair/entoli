import "dart:typed_data";

import "package:freezed_annotation/freezed_annotation.dart";

import "l10n/translation.dart";
import "cards/card_states.dart";
import "pull_request.dart";
import "work.dart";

export "cards/card_states.dart" show CardStates;
export "pull_request.dart";

part "models.freezed.dart";
part "models.g.dart";

/// What a permission decision was: run without asking, hold for the user, or
/// refuse outright.
enum PermissionDecision {
  allow,

  /// Escalate to the user — emit the approval banner and wait.
  ask,

  deny,
}

/// What decided a call's fate before it ran, recorded on the call's
/// [ToolResult] as `decidedBy`; null on a result from before the field existed.
enum PermissionSource {
  /// A standing rule matched, at the [PermissionTier] recorded beside it.
  rule,

  /// The classifier model decided, in auto mode.
  classifier,

  /// A human answered the banner.
  human,

  /// The approve mode ran it itself — `never`, including a sub-agent's.
  mode,

  /// A sandbox-denied command, rerun after the human answered; only old records
  /// carry it, kept so they still parse.
  rerun,

  /// The command parse vouched for it, every segment provably non-modifying,
  /// decided before any rule, model or person was asked.
  parse,

  /// The sandbox holds the run, so nothing judged it, in auto mode.
  sandbox,
}

/// Which tier carried the decision; a compound command's segments can be
/// covered by several.
enum PermissionTier {
  /// A banner answer, this one call only.
  once,

  /// A rule on the chat's `meta.json`, or an answer persisted there.
  chat,

  /// A rule on the chat's own project's `project.json`.
  project,

  /// A rule on the default project's — what General > Permissions edits,
  /// which every project inherits. Worded "the app's rules" in the UI.
  defaultProject,

  /// A rule granted for the rest of the running turn by an "always" banner
  /// answer; only old records carry it, kept so they still parse.
  runtime,
}

/// Where an instruction file was reached from; `renderInstructions` words the
/// same values into the model's prompt, off the one shared phrase table below.
enum InstructionKind {
  /// At the data dir's root: the user's, for every project.
  global,

  /// At the project workspace root, shared by its chats.
  project,

  /// Reached through an `@path` reference in another instructions file.
  imported,

  /// Found above a file the agent read, mid-turn.
  directory,

  /// Shipped by the app for a project whose turns read no file.
  bundled,
}

/// What [InstructionKind] reads as, on a label's drawer and in the model's
/// prompt, from one table so the two cannot disagree.
Phrase instructionKindPhrase(InstructionKind kind) => switch (kind) {
  InstructionKind.global => Phrase(
    (tr) => tr.transcript.theUsersGlobalInstructionsFor,
  ),
  InstructionKind.project => Phrase(
    (tr) => tr.transcript.projectWorkspaceInstructions,
  ),
  InstructionKind.imported => Phrase(
    (tr) => tr.transcript.instructionsImportedByAnotherFile,
  ),
  InstructionKind.directory => Phrase(
    (tr) => tr.transcript.instructionsForThisDirectory,
  ),
  InstructionKind.bundled => Phrase((tr) => tr.transcript.theAppsOwnNoteOn),
};

@freezed
abstract class ChatState with _$ChatState {
  const factory ChatState({
    required String id,
    required String title,
    required DateTime createdAt,
    required DateTime updatedAt,

    /// Which project's `chats/` this lives in; null is the default project, and
    /// the directory a chat is found in wins over this.
    String? project,

    /// Whether this chat is pinned, which also makes it non-temporary: pinning
    /// clears the TTL anchor and overrides `meta.tempChatTtl` to off.
    @Default(false) bool pinned,

    /// When this chat's temporary TTL was enabled, set once when the resolved
    /// TTL becomes non-off and cleared when it goes back, maintained by
    /// `ChatRepository.saveState`; the sidebar and the sweep read
    /// [tempTtlExpiresAt] rather than computing from this.
    DateTime? tempTtlSince,

    /// When this chat expires, denormalized as [tempTtlSince] plus the resolved
    /// duration and recomputed on every save so widening the window extends the
    /// chat from its original anchor.
    DateTime? tempTtlExpiresAt,

    /// Made from a share link and not yet enabled, so nothing runs until the
    /// user says they trust it. See "A shared chat" in
    /// packages/entoli_app/lib/ui/chat/AGENTS.md.
    @Default(false) bool imported,

    /// The chat whose agent started this one as a sub-session; on the state
    /// rather than in `meta.json` because the list reads it off every row.
    String? parent,

    /// The pull requests this chat's work is in, written by
    /// `ChatRepository.setPullRequests` alone: any other save keeps what is on
    /// disk.
    @Default(<PullRequest>[]) List<PullRequest> pullRequests,

    /// What was left in the composer when the chat was switched away from;
    /// written by `ChatRepository.setDraft` alone, and kept by any other save.
    /// Null when the composer held nothing.
    String? draft,

    /// The files the composer was holding for [draft], under the chat's
    /// `draft/`; empty when it held none.
    @Default(<DraftFile>[]) List<DraftFile> draftFiles,
  }) = _ChatState;

  factory ChatState.fromJson(Map<String, dynamic> json) =>
      _$ChatStateFromJson(json);
}

/// Whether this chat's TTL window has passed; the one place the sidebar filter,
/// the sweep and the on-open prompt ask it from, with null
/// [ChatState.tempTtlExpiresAt] meaning not temporary.
extension ChatStateTtl on ChatState {
  bool isExpired({DateTime? now}) {
    final expiresAt = tempTtlExpiresAt;
    return expiresAt != null && !expiresAt.isAfter(now ?? DateTime.now());
  }
}

/// One compaction on the thread being read: the summary stands in for
/// everything up to and including the message it names when the conversation
/// is put in front of a model, while the user still reads those messages;
/// derived by `replayTree` rather than persisted.
@freezed
sealed class ConversationCompaction with _$ConversationCompaction {
  const factory ConversationCompaction({
    required String upToMessageId,
    required String summary,

    /// The conversation's estimated size with the summary standing in, so the
    /// context page can say what compacting left; null on markers written
    /// before it existed.
    int? chatTokens,

    /// How many of the boundary message's parts the summary covers, for a
    /// compaction that landed inside a reply that was still being written: the
    /// rest of that reply is read verbatim. Null is the whole message, which is
    /// every marker written between turns.
    int? coveredParts,
  }) = _ConversationCompaction;

  factory ConversationCompaction.fromJson(Map<String, dynamic> json) =>
      _$ConversationCompactionFromJson(json);
}

/// What a reply's last request held, by segment, estimated at four characters
/// a token; [reported] is the provider's count for the whole where it gave one.
@freezed
abstract class ContextUsage with _$ContextUsage {
  const ContextUsage._();

  const factory ContextUsage({
    required int system,
    required int tools,

    /// The "About the user" block and the reply style, counted apart from the
    /// [system] prompt they sit in.
    required int profile,

    /// The user's and the project's AGENTS.md files, apart from the [system]
    /// message they are rendered into; zero on a reply from before it was
    /// counted, whose instructions are still in [system].
    @Default(0) int instructions,

    /// The instruction files in front of the model that are
    /// [InstructionRef.isLarge], which the Context page warns about.
    @Default([]) List<InstructionRef> largeInstructions,
    required int chat,
    int? reported,
  }) = _ContextUsage;

  factory ContextUsage.fromJson(Map<String, dynamic> json) =>
      _$ContextUsageFromJson(json);

  int get estimated => system + tools + profile + instructions + chat;

  int get total => reported ?? estimated;

  /// [segment] as a share of [total], so the parts sum to the provider's count.
  int share(int segment) =>
      estimated == 0 ? 0 : (segment * total / estimated).round();
}

extension Contexts on Chat {
  /// Each participant's context as the thread being read stands, keyed by
  /// author: their newest reply that has one, its chat taken from a
  /// compaction that came after it.
  Map<String, ContextUsage> get contexts {
    final marker = compactions.lastOrNull;
    final boundary = marker?.chatTokens == null
        ? -1
        : messages.indexWhere((m) => m.id == marker!.upToMessageId);
    final out = <String, ContextUsage>{};
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      final context = m.context;
      if (context == null || out.containsKey(m.author)) continue;
      out[m.author!] = i <= boundary
          ? context.copyWith(chat: marker!.chatTokens!, reported: null)
          : context;
    }
    return out;
  }
}

/// A full chat: state + message tree. Persisted across `state.json` + `conv.jsonl`.
@freezed
abstract class Chat with _$Chat {
  const factory Chat({
    required ChatState state,

    /// The thread being read, which is one path through the tree the log holds.
    @Default([]) List<Message> messages,

    /// For each message in [messages] that has any, the alternatives written
    /// beside it, oldest first and including the one being read; derived by
    /// `replayTree` rather than persisted.
    @Default({}) Map<String, List<String>> branches,

    /// The last message is a reply whose turn never finished, derived from the
    /// log by `endsUnfinished` rather than persisted.
    @Default(false) bool unfinished,

    /// [unfinished] with no end at all: the turn was cut off rather than
    /// given up, and Continue is its only way on.
    @Default(false) bool cutOff,

    /// The compaction markers on the thread being read, oldest first; derived
    /// by `replayTree` from the records.
    @Default([]) List<ConversationCompaction> compactions,

    /// What happened to each call after its turn, by the call's id and then the
    /// event's kind, the last of a kind standing; derived by `replayTree` from
    /// `callEvent` records, every kind kept whether this build reads it.
    @Default({}) Map<String, Map<String, Map<String, dynamic>>> callEvents,

    /// What happened to the chat's goal on the thread being read, in order,
    /// derived by `replayTree` from `goal` records so a rewind past where one
    /// was set takes it away with the message; the goal as it stands is
    /// `ChatGoals.goal`.
    @Default([]) List<GoalMark> goals,

    /// What happened to the chat's plan on the thread being read, in order,
    /// derived by `replayTree` from `plan` records so a rewind past the one
    /// that started it takes it away with the message; the plan as it stands
    /// is `ChatPlans.planState`.
    @Default([]) List<PlanMark> planMarks,

    /// Its dynamic cards' states, from `sm.json` rather than the log, which
    /// the repository fills in where it opens a chat.
    @Default(CardStates.none) CardStates cardStates,
  }) = _Chat;

  factory Chat.fromJson(Map<String, dynamic> json) => _$ChatFromJson(json);
}

/// What happened to a chat's goal; [answered] changes nothing and is kept so
/// that "nothing changed" is still a row the user can read.
enum GoalChange implements WorkChange {
  set,
  resumed,
  paused,
  cleared,
  met,
  blocked,
  answered;

  /// Whether this moved the goal; [answered] only says what it found, so the
  /// fold skips it.
  @override
  bool get changesWork => this != GoalChange.answered;

  /// A set starts a new goal, replacing any work the chat held before it.
  @override
  bool get startsWork => this == GoalChange.set;
}

/// One change to the chat's goal, said after the message [afterMessageId], with
/// [reason] saying why it stands where it does now; see "Goals" in
/// `packages/entoli_core/lib/model/goals.md`. [afterParts] is how many of that
/// message's parts the mark follows where it happened inside a reply that was
/// still being written; null is after the whole message.
@freezed
abstract class GoalMark with _$GoalMark {
  const factory GoalMark({
    required String afterMessageId,
    required GoalChange change,
    required String objective,
    String? reason,
    int? afterParts,
  }) = _GoalMark;

  factory GoalMark.fromJson(Map<String, dynamic> json) =>
      _$GoalMarkFromJson(json);
}

/// What happened to a chat's plan; [answered] changes nothing and is kept so
/// that "nothing changed" is still a row the user can read.
enum PlanChange implements WorkChange {
  /// The user approved the plan (Go).
  activated,
  resumed,
  paused,

  /// Every task was marked done in `PLAN.md`.
  done,
  cleared,
  answered;

  /// Whether this moved the plan; [answered] only says what it found, so the
  /// fold skips it.
  @override
  bool get changesWork => this != PlanChange.answered;

  /// Go starts the plan, replacing any work the chat held before it.
  @override
  bool get startsWork => this == PlanChange.activated;
}

/// One change to the chat's plan, said after the message [afterMessageId], with
/// [title] naming the plan the mark is about (a mark about another plan moves
/// nothing) and [reason] saying why it stands where it does now; [afterParts]
/// as for [GoalMark]. See "Plans" in
/// `packages/entoli_core/lib/model/goals.md`.
@freezed
abstract class PlanMark with _$PlanMark {
  const factory PlanMark({
    required String afterMessageId,
    required PlanChange change,
    String? title,
    String? reason,
    int? afterParts,
  }) = _PlanMark;

  factory PlanMark.fromJson(Map<String, dynamic> json) =>
      _$PlanMarkFromJson(json);
}

/// The `callEvent` kind saying a background job ended, its data a [JobEnd].
const jobEndedEvent = "jobEnded";

/// [events] with [data] as the call [callId]'s event of [kind], the last of
/// a kind standing: the one rule replay and a room writing live both fold by.
Map<String, Map<String, Map<String, dynamic>>> withCallEvent(
  Map<String, Map<String, Map<String, dynamic>>> events,
  String callId,
  String kind,
  Map<String, dynamic> data,
) => {
  ...events,
  callId: {...?events[callId], kind: data},
};

// Decoded once per event: a label reads its job's end on every streamed token.
final _jobEnds = Expando<JobEnd>();

/// The call events this build reads, typed.
extension CallEvents on Chat {
  JobEnd? jobEndOf(String callId) {
    final data = callEvents[callId]?[jobEndedEvent];
    if (data == null) return null;
    try {
      return _jobEnds[data] ??= JobEnd.fromJson(data);
    } on Object {
      // Written by a build whose JobEnd had another shape: no end to show.
      return null;
    }
  }
}

/// How a background job ended, carried in the chat since the job's log lives in
/// the workspace, which is not the chat's record and is not on a mirror.
@freezed
abstract class JobEnd with _$JobEnd {
  const factory JobEnd({
    required int jobId,

    /// Null where it was stopped rather than exiting.
    int? exitCode,

    /// The last lines of its log; see `jobTail`.
    required String tail,
  }) = _JobEnd;

  factory JobEnd.fromJson(Map<String, dynamic> json) => _$JobEndFromJson(json);
}

/// Where a message sits among the threads written at its point in the
/// conversation.
extension Threads on Chat {
  /// Every thread written where [messageId] is, oldest first; the message
  /// itself where nothing was ever branched there.
  List<String> threadsAt(String messageId) =>
      branches[messageId] ?? [messageId];

  int threadIndex(String messageId) => threadsAt(messageId).indexOf(messageId);

  /// The thread to move to, or null at either end; deliberately does not wrap,
  /// as an arrow that comes back reads as having done nothing.
  String? threadBeside(String messageId, int step) {
    final to = threadIndex(messageId) + step;
    final threads = threadsAt(messageId);
    return to < 0 || to >= threads.length ? null : threads[to];
  }

  /// The user message that produced [messageId] — itself when it is one,
  /// otherwise the closest one above it.
  Message? promptOf(String messageId) {
    final from = messages.indexWhere((m) => m.id == messageId);
    if (from < 0) return null;
    final at = messages.lastIndexWhere((m) => m.role == MessageRole.user, from);
    return at < 0 ? null : messages[at];
  }

  /// The reply [messageId] names — itself when it is one, otherwise the first
  /// one under it.
  Message? replyOf(String messageId) {
    final from = messages.indexWhere((m) => m.id == messageId);
    if (from < 0) return null;
    final at = messages.indexWhere(
      (m) => m.role == MessageRole.assistant,
      from,
    );
    return at < 0 ? null : messages[at];
  }

  /// Whether replacing [message] should leave it behind as a thread to go back
  /// to; a turn stopped before it said anything is not one, and anything said
  /// after it is, which is also what makes deleting safe.
  bool worthAThread(Message message) =>
      message.parts.isNotEmpty || messages.lastOrNull?.id != message.id;

  /// What this becomes when a turn opening with [turn] starts, on the end of
  /// the conversation or in place of a [replacing] that cuts the thread back to
  /// it; `replayTree` has to make the same of the records, which
  /// `chat_controller_test.dart`'s "what a branch puts on screen is what a
  /// reload reads back" pins.
  Chat withTurn(List<Message> turn, {Message? replacing}) {
    if (replacing == null) {
      return copyWith(
        messages: [...messages, ...turn],
        unfinished: false,
        cutOff: false,
      );
    }
    final at = messages.indexWhere((m) => m.id == replacing.id);
    assert(at >= 0, "${replacing.id} is not on the thread being read");
    final kept = messages.take(at).toList();
    final threads = [...threadsAt(replacing.id), turn.first.id];
    if (!worthAThread(replacing)) threads.remove(replacing.id);
    return copyWith(
      messages: [...kept, ...turn],
      branches: {
        // A branch below this one went with the thread it was on.
        for (final message in kept) message.id: ?branches[message.id],
        if (threads.length > 1) turn.first.id: threads,
      },
      unfinished: false,
      cutOff: false,
    );
  }
}

enum MessageRole { system, user, assistant, tool }

/// What the user's tap on an [IntegrationRequestPart]'s card came to.
enum IntegrationAnswer {
  /// Allowed, and the system granted it: the integration is on.
  allowed,

  /// Cancelled in the dialog.
  cancelled,

  /// Allowed, but the system refused it.
  refused,
}

/// One message of a conversation; which thread it is on and what it was written
/// as an alternative to are in the log rather than here, for `replayTree`.
@freezed
abstract class Message with _$Message {
  const factory Message({
    required String id,
    required MessageRole role,
    required DateTime createdAt,
    @Default([]) List<MessagePart> parts,

    /// The `/skill` and `@agent` this message named that the library knew when
    /// it was sent, as written, not what they meant; see "Skills and agents" in
    /// `packages/entoli_core/lib/model/AGENTS.md`.
    @Default([]) List<String> references,

    /// The participant who wrote this reply, sigil on, as spelled in
    /// [references]; a user's message has none.
    String? author,

    /// The members the room routed this say to, sigils on as typed, in the
    /// order mentioned; stamped on a reply when it closes `done`
    /// (`TurnEndRecord.addressees`).
    @Default([]) List<String> addressees,

    /// The room's Omada state when this turn was opened, written on the turn's
    /// first message; null on any other message and on one from before
    /// sections existed.
    bool? omadaOn,

    /// True on a say the user spoke in voice mode, whose reply is read aloud;
    /// null on everything else.
    bool? spoken,

    /// On a [spoken] say handed on by the voice of a live conversation: what
    /// the two said that the agent had not been given; a field rather than a
    /// part, which a paired device on an older build could not read.
    @JsonKey(includeIfNull: false) List<VoiceExchange>? voiceContext,

    /// Who said a user's message where the user did not. Null on the user's
    /// own and on replies.
    MessageSender? sender,

    /// A reply's context as its last request held it, written on the turn's
    /// close (`TurnEndRecord.context`); null on a turn that never closed.
    ContextUsage? context,

    /// Who wrote a reply: the id of the provider it came through and the latest
    /// model call's model id (`UsageRecord`); null on a user's message.
    String? provider,
    String? model,

    /// The tokens the reply took to write, summed over every model call in it;
    /// null where no provider said rather than a guess.
    int? outputTokens,

    /// A reaction the user took back, or a say taken back before its turn
    /// (`RetractRecord`); null on everything else.
    Retraction? retraction,
  }) = _Message;

  factory Message.fromJson(Map<String, dynamic> json) =>
      _$MessageFromJson(json);
}

/// What the user said to the voice of a live conversation and what it said
/// aloud to that, either empty where that side said nothing.
@freezed
abstract class VoiceExchange with _$VoiceExchange {
  const factory VoiceExchange({
    @Default("") String heard,
    @Default("") String said,
  }) = _VoiceExchange;

  factory VoiceExchange.fromJson(Map<String, dynamic> json) =>
      _$VoiceExchangeFromJson(json);
}

/// Who said a message in the user's place.
enum MessageSender {
  /// The agent of the chat that started this one as a sub-session.
  parentAgent,

  /// The app, waking the agent for a report.
  app,
}

/// How a reaction was taken back; either way it is off the message it answered,
/// and what differs is whether it was ever said to anyone.
enum Retraction {
  /// Its turn had started, or finished: it stays in what the model reads,
  /// since the reply after it answers it.
  afterItsTurn,

  /// It was still waiting for its turn, which never ran: as far as the model
  /// is concerned it was never said.
  beforeItsTurn,
}

/// Polymorphic part of a message; `responseId` names the provider response it
/// came out of, since a provider handed a reasoning block that outlived the
/// tool call it preceded rejects the turn.
@freezed
sealed class MessagePart with _$MessagePart {
  const factory MessagePart.text({required String text, String? responseId}) =
      TextPart;

  /// The model thinking out loud, kept out of [TextPart] because it is not the
  /// reply; [durationMs] is null while it is still being written, and
  /// [signature] is Anthropic's, which rejects a tool-use turn whose thinking
  /// comes back unsigned, so nothing else reads it.
  const factory MessagePart.reasoning({
    required String text,
    int? durationMs,
    String? signature,
    String? responseId,
  }) = ReasoningPart;
  const factory MessagePart.toolCall({
    required ToolCall toolCall,
    String? responseId,
  }) = ToolCallPart;
  const factory MessagePart.toolResult({required ToolResult result}) =
      ToolResultPart;

  /// A command the user ran themselves with `!`, not a [ToolCallPart] since no
  /// model asked for it; [command] is here as well as in the prompt above
  /// because the projection words one message at a time. [cwd] is the
  /// directory the chat's shell was left in, which the projection turns into
  /// the note a later turn reads.
  const factory MessagePart.shellRun({
    required String command,
    required int returnCode,
    required String output,
    String? exceptionInfo,
    String? cwd,
    @Default([]) List<String> violations,

    /// Where the whole of [output] was saved, as [ToolResult.outputFile] is.
    String? outputFile,
  }) = ShellRunPart;
  const factory MessagePart.file({
    required String resource,
    required String filename,
    required String mimeType,
  }) = FilePart;

  /// [trace] is the stack of an exception nothing expected, kept for whoever
  /// reads `conv.jsonl` after the fact; nothing on screen shows it.
  const factory MessagePart.error({required String message, String? trace}) =
      ErrorPart;

  /// An HTML page the model rendered, saved under the chat's `artifacts/` dir
  /// and viewable in the app; the HTML lives on disk, not in the log.
  const factory MessagePart.artifact({
    required String artifactId,
    required String entryFile,
    required String title,
  }) = ArtifactPart;

  /// A skill the model drafted and packaged for the user to install;
  /// [installId] names the staged `.skill` package under the chat's directory,
  /// and the package lives on disk, not in the log. The name, description and
  /// body are read back from the package on the preview page, not carried on
  /// the part.
  const factory MessagePart.skillInstall({
    required String installId,
    required String title,
  }) = SkillInstallPart;

  /// The agent asking the user to switch on the integration [integration], for
  /// [reason], a card the user taps to answer; [label] is its name, kept so a
  /// build that does not know the kind can still say it. See "Asking for one"
  /// in `packages/entoli_core/lib/agent/integrations/AGENTS.md`.
  const factory MessagePart.integrationRequest({
    required String requestId,
    required String integration,
    required String label,
    required String reason,
  }) = IntegrationRequestPart;

  /// What says the message it is in answers the integration request
  /// [requestId], beside the notification's text, which is what the model
  /// reads, so a request is answered once; [author] is the handle of whoever
  /// asked, which routing reads the way it reads a reaction's.
  const factory MessagePart.integrationAnswer({
    required String requestId,
    String? author,

    /// Null for an answer a later build added, which this build reads as
    /// answered with an outcome it cannot name.
    @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)
    IntegrationAnswer? answer,
  }) = IntegrationAnswerPart;

  /// A permission the turn asked for and the answer it got, recorded as a part
  /// rather than a [ToolCallPart] since no model chose it; the turn-scoped view
  /// state carries the live banner, and this part is what a reload draws.
  const factory MessagePart.approval({
    required String approvalId,
    required String toolName,
    String? argumentsText,
    @Default([]) List<String> deniedDirs,
    required String answer,
  }) = ApprovalPart;

  /// The instruction files this turn was the first to read into the model's
  /// context, one part per first reach; the content itself rides the per-turn
  /// system message, so this is the record of the read. A later turn
  /// re-reading the same file writes nothing, the claim being decided against
  /// what the history already records.
  const factory MessagePart.instructions({
    required List<InstructionRef> files,
  }) = InstructionsPart;

  /// A message the user sent while this turn ran, read at the step boundary it
  /// arrived before, inside the reply rather than a message of its own; see
  /// "Steering a turn" in `packages/entoli_core/lib/model/room/AGENTS.md`.
  const factory MessagePart.steer({required Message message}) = SteerPart;

  /// The user reacting to the message [messageId] with [emoji], [author] its
  /// handle where a participant wrote it; [excerpt] is the start of what it
  /// said, since the model is never shown [messageId]. See "Reactions" in
  /// `packages/entoli_core/lib/model/AGENTS.md`.
  const factory MessagePart.reaction({
    required String messageId,
    required String emoji,
    String? author,
    @Default("") String excerpt,
  }) = ReactionPart;

  /// The prompt an MCP server gave for the user's `/server:prompt`, as it was
  /// when they sent it, kept because it is the server's to change; see
  /// "Prompts" in `packages/entoli_core/lib/agent/mcp/AGENTS.md`.
  const factory MessagePart.mcpPrompt({
    required String server,
    required String prompt,
    required String text,
  }) = McpPromptPart;

  factory MessagePart.fromJson(Map<String, dynamic> json) =>
      _$MessagePartFromJson(json);
}

/// Past how many characters an instruction file is worth warning about: it
/// still loads whole. Claude Code's number.
const largeInstructionChars = 40000;

@freezed
abstract class InstructionRef with _$InstructionRef {
  const factory InstructionRef({
    required String path,
    required InstructionKind kind,

    /// How long the file was when read; zero in a log from before it was kept.
    @Default(0) int chars,
  }) = _InstructionRef;

  const InstructionRef._();

  bool get isLarge => chars > largeInstructionChars;

  factory InstructionRef.fromJson(Map<String, dynamic> json) =>
      _$InstructionRefFromJson(json);
}

@freezed
abstract class ToolCall with _$ToolCall {
  /// [signature] is Gemini's `thought_signature`: it rejects a replayed call
  /// that comes back without it, so the log keeps it for the projection to hand
  /// back.
  const factory ToolCall({
    required String id,
    required String name,
    String? argumentsJson,
    String? argumentsText,
    String? signature,

    /// What the call shows from the moment it starts, before a result can
    /// carry a card of its own; the result's [ToolResult.card] stands in for
    /// it once there is one.
    ToolCard? card,
  }) = _ToolCall;

  factory ToolCall.fromJson(Map<String, dynamic> json) =>
      _$ToolCallFromJson(json);
}

@freezed
abstract class ToolResult with _$ToolResult {
  /// [cwd] is the directory the chat's shell was left in, the fact a directory
  /// move is rather than the wording of it; the projection words the change
  /// into a note.
  const factory ToolResult({
    required String callId,
    required int returnCode,
    required String output,
    String? exceptionInfo,
    String? cwd,

    /// The background job the call started: a fact rather than the wording
    /// of [output], which is the model's to read.
    int? jobId,
    @Default([]) List<String> violations,

    /// Whether the call was answered saying its work goes on in the
    /// background: a job moved there, or a sub-agent started or moved there.
    /// A fact like [jobId], so carrying one on reads what the call answered
    /// rather than what it asked for.
    @Default(false) bool backgrounded,

    /// Where the whole of [output] was saved because it was too large to word
    /// in full, as the path the model was given; null where it was worded in
    /// full or the save failed. See "Tools" in
    /// `packages/entoli_core/lib/agent/tools/AGENTS.md`.
    String? outputFile,

    /// What happened since the last call that the model should hear, beside the
    /// result rather than inside [output], which for some tools is data a
    /// reader parses back.
    @Default([]) List<String> notes,

    /// Whether someone other than the user may have written [output], as a
    /// web page or an email: the projection words it between tags.
    @Default(false) bool untrusted,

    /// What decided this call's fate before it ran, and the tiers that spoke;
    /// null on a result from before the field existed and where nothing stood
    /// in front of the call. The mode's default posture of asking is not a
    /// decision to record, the banner it raises being its own record.
    PermissionSource? decidedBy,
    @Default([]) List<PermissionTier> decidedTier,

    /// What the decider said, recorded rather than inferred from the exit code,
    /// which says whether the command ran but not why it was held.
    PermissionDecision? decided,

    /// What the user is shown of the result beside [output], the model reading
    /// only [output]; null for most tools.
    ToolCard? card,
  }) = _ToolResult;

  const ToolResult._();

  factory ToolResult.fromJson(Map<String, dynamic> json) =>
      _$ToolResultFromJson(json);

  /// The [card] the user is shown: none for a call that failed.
  ToolCard? get shownCard => returnCode == 0 ? card : null;
}

/// A tool result drawn as a card, [data] being the card's own JSON; a build
/// with no renderer for [kind] shows the call's label alone. See "Cards" in
/// `packages/entoli_core/lib/transcript/AGENTS.md`.
@freezed
abstract class ToolCard with _$ToolCard {
  const factory ToolCard({
    required String kind,
    @Default(1) int version,
    required Map<String, dynamic> data,

    /// A skill's card carries its layout XML, so it draws wherever the log
    /// goes, with or without the skill.
    String? layout,

    /// And its Lua script where it is dynamic, for the same reason.
    String? script,

    /// Its images, each `<img>` `src` as filled in to the resource it was
    /// copied to: chat attachments, so the log carries names, not bytes.
    Map<String, String>? images,
  }) = _ToolCard;

  factory ToolCard.fromJson(Map<String, dynamic> json) =>
      _$ToolCardFromJson(json);
}

/// A file the composer is holding, on its way to the chat's `resources/`; once
/// saved it is a [FilePart] of the message and the bytes are read back from
/// disk.
class Attachment {
  const Attachment({
    required this.filename,
    required this.mimeType,
    required this.bytes,
  });

  final String filename;
  final String mimeType;
  final Uint8List bytes;
}

/// A message back in the composer's hands: a steer taken back unread.
typedef Draft = ({String text, List<Attachment> attachments});

/// Whether [draft] holds nothing worth keeping.
bool draftIsEmpty(Draft draft) =>
    draft.text.isEmpty && draft.attachments.isEmpty;

/// [ChatState] without its composer draft, which stays on the device it was
/// typed on.
extension ChatStateWithoutDraft on ChatState {
  ChatState get withoutDraft => draft == null && draftFiles.isEmpty
      ? this
      : copyWith(draft: null, draftFiles: const []);
}

/// A file a saved draft is holding, under the directory its owner keeps: a
/// chat's `draft/`, or the new-chat screen's own.
@freezed
abstract class DraftFile with _$DraftFile {
  const factory DraftFile({
    required String resource,
    required String filename,
    required String mimeType,
  }) = _DraftFile;

  factory DraftFile.fromJson(Map<String, dynamic> json) =>
      _$DraftFileFromJson(json);
}

/// What the composer's `+` button can attach: an image is a file narrowed
/// down to, a photo one the camera takes.
enum AttachmentKind { image, photo, file }

@freezed
abstract class ToolApproval with _$ToolApproval {
  const factory ToolApproval({
    required String id,
    required String toolName,
    String? argumentsJson,

    String? argumentsText,

    /// The directories a re-prompt banner is agreeing to, what the sandbox
    /// refused while the command ran; empty for an ordinary banner.
    @Default([]) List<String> deniedDirs,

    /// Whether the call asks to run outside the sandbox (`bash`'s
    /// `unsandboxed`): its "always" is a no-sandbox rule for the command.
    @Default(false) bool unsandboxed,

    /// Whether the call asks for the network (`bash`'s `network`), its writes
    /// still confined.
    @Default(false) bool network,

    /// The sub-agent asking, as `@explore s1`; null where the chat's own
    /// agent asks.
    String? asker,
  }) = _ToolApproval;

  factory ToolApproval.fromJson(Map<String, dynamic> json) =>
      _$ToolApprovalFromJson(json);
}

enum ApprovalResponse {
  allow,

  deny,

  /// Allow, and write the rule on the chat's `meta.json`; read back by the
  /// backend as [allow], the persisted rule being the durable half.
  alwaysAllowChat,

  /// Allow, and write the rule on the project's `project.json`.
  alwaysAllowProject;

  /// Whether the answer grants the call at all, however it persists.
  bool get isAllow =>
      this == allow || this == alwaysAllowChat || this == alwaysAllowProject;
}

@freezed
abstract class ModelOption with _$ModelOption {
  const factory ModelOption({
    required String providerId,
    required String modelId,
    String? label,
  }) = _ModelOption;

  factory ModelOption.fromJson(Map<String, dynamic> json) =>
      _$ModelOptionFromJson(json);
}

/// A [ModelOption] as it is stored and passed around: a pair or nothing, since
/// two endpoints can offer the same model id.
typedef ModelChoice = ({String? providerId, String? modelId});

/// Nothing picked, which a model setting reads as Automatic.
const ModelChoice noModel = (providerId: null, modelId: null);

/// A model setting the user turned off, as it is stored. See "The model
/// catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`.
const ModelChoice modelOff = (providerId: "off", modelId: null);

/// What a message can address, the character that starts one, and the directory
/// the files defining them live in, a skill's holding a `SKILL.md` and an
/// agent's flat `.md` files.
enum CompletionKind {
  skill("/", "skills"),
  agent("@", "agents");

  const CompletionKind(this.trigger, this.folder);
  final String trigger;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      skill => tr.model.skills,
      agent => tr.model.agents,
    },
  );

  /// The directory the files defining them live in, and the marketplace site's
  /// section path too
  /// (`byterepair.github.io/entoli-marketplace/<folder>/index.json`); renaming
  /// either half must rename both.
  final String folder;
}

/// An entry in the composer's `/` or `@` menu, built from a `PromptDocument`
/// and never deserialized, the file on disk being the persisted form.
@freezed
abstract class CompletionOption with _$CompletionOption {
  const factory CompletionOption({
    required String name,
    String? description,
    String? argumentHint,
  }) = _CompletionOption;
}

/// Who wrote a reply and what it took, one model call at a time.
extension MessageUsage on Message {
  /// This reply with one more model call's usage: the newest provider and
  /// model, and its tokens added to the others'.
  Message withUsage(String? provider, String? model, int? outputTokens) =>
      copyWith(
        provider: provider ?? this.provider,
        model: model ?? this.model,
        outputTokens: outputTokens == null
            ? this.outputTokens
            : (this.outputTokens ?? 0) + outputTokens,
      );
}

/// Text and files are scattered across parts; almost every caller wants one
/// kind at a time.
extension MessageParts on Message {
  String get plainText => _textOf(parts);

  /// The text after the last tool call, without the narration between calls;
  /// all of it where nothing follows the last call.
  String get finalText {
    final last = parts.lastIndexWhere(
      (p) => p is ToolCallPart || p is ToolResultPart,
    );
    final after = _textOf(parts.skip(last + 1));
    return after.trim().isEmpty ? plainText : after;
  }

  /// Whether [plainText]'s last word is whole: it ends in whitespace, or a part
  /// that is not text follows it; what lets speech say a sentence that ends the
  /// text so far.
  bool get textEnded {
    final last = parts.lastOrNull;
    if (last is! TextPart) return true;
    return last.text.isNotEmpty &&
        last.text.trimRight().length < last.text.length;
  }

  static String _textOf(Iterable<MessagePart> parts) =>
      parts.whereType<TextPart>().map((p) => p.text).join("\n");

  bool get hasText =>
      parts.whereType<TextPart>().any((p) => p.text.trim().isNotEmpty);

  Iterable<FilePart> get files => parts.whereType<FilePart>();

  McpPromptPart? get mcpPrompt => parts.whereType<McpPromptPart>().firstOrNull;

  /// Results by the call they answer, which are parts of their own but one
  /// thing that happened with the call.
  Map<String, ToolResult> get toolResults => {
    for (final part in parts.whereType<ToolResultPart>())
      part.result.callId: part.result,
  };
}

extension ChatTitle on String {
  String get orUntitled => titled(englishWords);

  /// [orUntitled] as it is drawn.
  String titled(Translations tr) => isEmpty ? tr.model.untitled : this;
}
