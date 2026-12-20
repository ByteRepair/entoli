import "dart:typed_data";

import "package:freezed_annotation/freezed_annotation.dart";

import "l10n/translation.dart";
import "cards/card_states.dart";
import "pull_request.dart";

export "cards/card_states.dart" show CardStates;
export "pull_request.dart";

part "models.freezed.dart";
part "models.g.dart";

/// What a permission decision was: run without asking, hold for the user,
/// or refuse outright. The gate's verdict — what a rule records, what the
/// classifier returns, what a banner answer amounts to.
enum PermissionDecision {
  /// Run it without asking.
  allow,

  /// Escalate to the user — emit the approval banner and wait.
  ask,

  /// Refuse it outright, without running or asking.
  deny,
}

/// What decided a call's fate before it ran. Recorded on the call's
/// [ToolResult] as `decidedBy`, so the label and its drawer say not just
/// "allowed" but what allowed it. Null on a result from before the field
/// existed — the UI then says nothing.
enum PermissionSource {
  /// A standing rule matched, at the [PermissionTier] recorded beside it.
  rule,

  /// The classifier model decided, in auto mode.
  classifier,

  /// A human answered the banner.
  human,

  /// The approve mode ran it itself — `never`, including a sub-agent's.
  mode,

  /// A sandbox-denied command, rerun after the human answered. Only old
  /// records carry it; kept so they still parse.
  rerun,

  /// The command parse vouched for it — every segment provably
  /// non-modifying — decided before any rule, model or person was asked.
  parse,
}

/// Which tier carried the decision. A compound command's segments can be
/// covered by several, so the record is the list of the ones that spoke.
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

  /// A rule granted for the rest of the running turn, by an "always"
  /// banner answer. Only old records carry it; kept so they still parse.
  runtime,
}

/// Where an instruction file was reached from — what the turn was reading
/// when it loaded, and so what a label about the read says. Lives in the
/// domain beside the part that records it; `renderInstructions` words the
/// same values into the model's prompt, off the one shared phrase table
/// below.
enum InstructionKind {
  /// At the data dir's root: the user's, for every project.
  global,

  /// At the project workspace root, shared by its chats.
  project,

  /// Reached through an `@path` reference in another instructions file.
  imported,

  /// Found above a file the agent read, mid-turn.
  directory,

  /// Shipped by the app for a project whose turns read no file: the note
  /// stands in for the instruction files.
  bundled,
}

/// Why an instruction file did not go into the prompt whole.
enum InstructionOutcome {
  /// Only the start of the file went in; the rest is left to `read`.
  truncated,

  /// The file is over the hard byte cap and was not read.
  skippedTooLarge,

  /// The instruction budget was exhausted before this file could be sent.
  skippedOverBudget,
}

/// An instruction file the budget could not carry whole. Kept beside the
/// files that were loaded so the activity label, the model's prompt and the
/// Context page all describe the same outcome.
@freezed
abstract class InstructionNotice with _$InstructionNotice {
  const factory InstructionNotice({
    required String path,
    required InstructionKind kind,
    required InstructionOutcome outcome,

    /// The file's length in characters. For a file skipped before it was
    /// read — one over the hard byte cap — its size in bytes.
    required int totalChars,

    /// How many leading characters were included; zero when skipped.
    @Default(0) int includedChars,

    /// For a truncated file, the 1-indexed line to resume reading at, for the
    /// `read` tool's offset.
    int? continueAtLine,
  }) = _InstructionNotice;

  factory InstructionNotice.fromJson(Map<String, dynamic> json) =>
      _$InstructionNoticeFromJson(json);
}

/// What [InstructionKind] reads as, on a label's drawer and in the model's
/// prompt. One table so the two cannot disagree — the `outcomeText` pattern.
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

/// What [InstructionOutcome] reads as in an activity's drawer.
Phrase instructionOutcomePhrase(InstructionOutcome outcome) =>
    switch (outcome) {
      InstructionOutcome.truncated => Phrase(
        (tr) => tr.transcript.instructionsTruncated,
      ),
      InstructionOutcome.skippedTooLarge => Phrase(
        (tr) => tr.transcript.instructionsSkippedTooLarge,
      ),
      InstructionOutcome.skippedOverBudget => Phrase(
        (tr) => tr.transcript.instructionsSkippedOverBudget,
      ),
    };

@freezed
abstract class ChatState with _$ChatState {
  const factory ChatState({
    required String id,
    required String title,
    required DateTime createdAt,
    required DateTime updatedAt,

    /// Which project's `chats/` this lives in. Null is the default project —
    /// the data directory itself, where every chat was before there were any.
    /// The directory a chat is found in wins over this: a chat moved by hand
    /// is in the project it was moved to.
    String? project,

    /// Whether this chat is pinned. Pinned chats sit under a "Pinned" heading
    /// ahead of the date groups in the sidebar, show a pin in the chat title
    /// bar, and cannot be temporary — pinning clears the TTL anchor and
    /// overrides `meta.tempChatTtl` to off. Set by `ChatRepository.pinChat`,
    /// cleared by `unpinChat`.
    @Default(false) bool pinned,

    /// When this chat's temporary TTL was enabled. Set once when the resolved
    /// TTL becomes non-off, cleared when it goes back to off. Maintained by
    /// `ChatRepository.saveState`, which sees the resolved TTL; the sidebar
    /// and the sweep read [tempTtlExpiresAt] rather than computing from this.
    DateTime? tempTtlSince,

    /// When this chat expires, denormalized as [tempTtlSince] + the resolved
    /// duration. Recomputed on every save so widening the app/project window
    /// extends an existing chat from its original anchor. The sidebar hides a
    /// chat once this is in the past; the background sweep deletes it.
    DateTime? tempTtlExpiresAt,

    /// Made from a share link and not yet enabled: someone else wrote every
    /// message, thought and file in it, so nothing runs until the user says
    /// they trust it. See "A shared chat" in
    /// packages/entoli_app/lib/ui/chat/AGENTS.md.
    @Default(false) bool imported,

    /// The chat whose agent started this one as a sub-session, which the
    /// sidebar draws it inside. On the state rather than in `meta.json` for
    /// the reason [pinned] is: the list reads it off every row. A parent no
    /// longer in the list leaves the chat standing on its own.
    String? parent,

    /// The pull requests this chat's work is in. Written by
    /// `ChatRepository.setPullRequests` alone: any other save keeps what is on
    /// disk.
    @Default(<PullRequest>[]) List<PullRequest> pullRequests,
  }) = _ChatState;

  factory ChatState.fromJson(Map<String, dynamic> json) =>
      _$ChatStateFromJson(json);
}

/// Whether this chat's TTL window has passed. The one place the sidebar
/// filter, the background sweep and the on-open prompt ask it from, so they
/// agree. Null [ChatState.tempTtlExpiresAt] means the chat is not temporary.
extension ChatStateTtl on ChatState {
  bool isExpired({DateTime? now}) {
    final expiresAt = tempTtlExpiresAt;
    return expiresAt != null && !expiresAt.isAfter(now ?? DateTime.now());
  }
}

/// One compaction on the thread being read, as the log records it. The
/// summary stands in for everything up to and including the message it names
/// when the conversation is put in front of a model; the user still reads
/// those messages, the divider saying where the summary took over. Derived by
/// `replayTree` from the records rather than persisted as state, like
/// `Chat.branches`: a rewind past the boundary drops the marker the same way
/// it drops the messages under it.
@freezed
sealed class ConversationCompaction with _$ConversationCompaction {
  const factory ConversationCompaction({
    required String upToMessageId,
    required String summary,

    /// The conversation's estimated size with the summary standing in, so the
    /// context page can say what compacting left before the next request
    /// measures it. Null on markers written before it existed.
    int? chatTokens,
  }) = _ConversationCompaction;

  factory ConversationCompaction.fromJson(Map<String, dynamic> json) =>
      _$ConversationCompactionFromJson(json);
}

/// What a reply's last request held, by segment, estimated at four characters
/// a token. [reported] is the provider's count for the whole, where it gave
/// one; the segments are always ours, the split being what no provider says.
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
    /// message they are rendered into. Zero on a reply from before it was
    /// counted, whose instructions are still in [system].
    @Default(0) int instructions,

    /// The instruction files the last request could not carry whole. Kept on
    /// the usage so the Context page can show what the model was not given
    /// after the activity label has scrolled away.
    @Default([]) List<InstructionNotice> instructionNotices,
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
    /// beside it — oldest first, including the one being read. Derived by
    /// `replayTree` rather than persisted, like [unfinished]: the tree is in
    /// the records, and a message on its own says nothing about it.
    @Default({}) Map<String, List<String>> branches,

    /// The last message is a reply whose turn never finished, and so is one to
    /// offer to carry on. Derived from the log by `endsUnfinished` rather than
    /// persisted — the absence of a closing record is the whole of it.
    @Default(false) bool unfinished,

    /// [unfinished] with no end at all: the turn was cut off rather than
    /// given up, and Continue is its only way on.
    @Default(false) bool cutOff,

    /// The compaction markers on the thread being read, oldest first — see
    /// [ConversationCompaction]. Derived by `replayTree` from the records, so
    /// a rewind past a boundary drops the marker the same way it drops the
    /// messages under it.
    @Default([]) List<ConversationCompaction> compactions,

    /// What happened to each call after its turn, by the call's id and then
    /// the event's kind, the last of a kind standing. Derived by `replayTree`
    /// from `callEvent` records, every kind kept whether this build reads it
    /// or not; the typed reading is [CallEvents].
    @Default({}) Map<String, Map<String, Map<String, dynamic>>> callEvents,

    /// What happened to the chat's goal on the thread being read, in order —
    /// see [GoalMark]. Derived by `replayTree` from `goal` records, so a
    /// restart rebuilds the goal from the log and a rewind past where one was
    /// set takes it away with the message. The goal as it stands is
    /// `ChatGoals.goal`, the fold of these.
    @Default([]) List<GoalMark> goals,

    /// Its dynamic cards' states, from `sm.json` rather than the log, which
    /// the repository fills in where it opens a chat.
    @Default(CardStates.none) CardStates cardStates,
  }) = _Chat;

  factory Chat.fromJson(Map<String, dynamic> json) => _$ChatFromJson(json);
}

/// What happened to a chat's goal, as a [GoalMark] records it.
///
/// [answered] is the one that changes nothing: a `/goal` that had no goal to
/// clear, or a goal to pause, and said so. It is kept so that "nothing
/// changed" is still a row the user can read, where every other change is.
enum GoalChange {
  set,
  resumed,
  paused,
  cleared,
  met,
  blocked,
  answered;

  /// Whether this moved the goal. [answered] only says what it found, so the
  /// fold skips it and the drawer says "No change" rather than naming a state
  /// it never left the goal in. The one place that fact is written.
  bool get changesGoal => this != GoalChange.answered;
}

/// One change to the chat's goal, said after the message [afterMessageId] —
/// the `/goal` that set it, the reply whose review found it met, the last
/// message when the user paused it. [objective] is the goal it was about;
/// [reason] why it stands where it does now, where there is one. See "Goals"
/// in `packages/entoli_core/lib/model/AGENTS.md`.
@freezed
abstract class GoalMark with _$GoalMark {
  const factory GoalMark({
    required String afterMessageId,
    required GoalChange change,
    required String objective,
    String? reason,
  }) = _GoalMark;

  factory GoalMark.fromJson(Map<String, dynamic> json) =>
      _$GoalMarkFromJson(json);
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
  /// How the background job [callId] started ended, where the log says.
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

/// How a background job ended, as the chat keeps it: the job's log lives in
/// the workspace, which is not the chat's record and is not on a mirror, so
/// the end of it is carried here.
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
/// conversation. The counter under a message, and what its arrows move between.
extension Threads on Chat {
  /// Every thread written where [messageId] is, oldest first. One entry — the
  /// message itself — where nothing was ever branched there.
  List<String> threadsAt(String messageId) =>
      branches[messageId] ?? [messageId];

  /// Which of [threadsAt] is being read, counting from zero.
  int threadIndex(String messageId) => threadsAt(messageId).indexOf(messageId);

  /// The thread to move to, or null at either end. Deliberately does not wrap:
  /// an arrow that comes back to where it started reads as having done nothing.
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
  /// one under it. Null where the turn has none, which is a prompt whose only
  /// reply has been deleted.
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
  /// to. A turn stopped before it said anything is not one: the counter under
  /// the answer would offer a blank page. Anything said after it is worth
  /// keeping even so — the reply stayed empty, but the conversation went on
  /// under it, and that is not something to delete for the sake of a counter.
  /// That second half is also what makes deleting safe: nothing is below a
  /// message this refuses.
  ///
  /// Both askers are writers — [withTurn] for the conversation on screen, the
  /// controller for the record that says the same thing. `replayTree` never
  /// asks, because the record already carries what was decided. So this is not
  /// `TurnEnd.resumable`, which a reader and a writer have to agree on; it is
  /// on [Chat] because a message alone cannot answer the second half.
  ///
  /// It only ever decides about a reply. A prompt always carries a `TextPart`,
  /// empty text and all — see `ChatRoom._prompt` — so an edit branches
  /// whatever was typed.
  bool worthAThread(Message message) =>
      message.parts.isNotEmpty || messages.lastOrNull?.id != message.id;

  /// What this becomes when a turn opening with [turn] starts: on the end of
  /// the conversation, or — where [replacing] names a message — in place of
  /// that one, which cuts the thread back to it and counts the first new
  /// message among the threads there.
  ///
  /// A [replacing] that is not [worthAThread] is *replaced* rather than kept
  /// beside its replacement, so it leaves no counter behind.
  ///
  /// This is what `replayTree` will make of the records the turn writes, said
  /// here as well so an edit or a regenerate does not cost a reload of the log
  /// to draw. The two have to agree, and what pins that is
  /// `chat_controller_test.dart`'s "what a branch puts on screen is what a
  /// reload reads back", which compares both the messages and the branches.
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

/// One message of a conversation. Which thread it is on, and what it was
/// written as an alternative to, are in the log rather than here — see
/// `replayTree`, which is the only thing that can answer either.
@freezed
abstract class Message with _$Message {
  const factory Message({
    required String id,
    required MessageRole role,
    required DateTime createdAt,
    @Default([]) List<MessagePart> parts,

    /// The `/skill` and `@agent` this message named that the library knew
    /// when it was sent, as written — `/review`, `@researcher`. Names, not
    /// what they meant: a reader looks each up in the library as it is. See
    /// "Skills and agents" in `packages/entoli_core/lib/model/AGENTS.md`.
    @Default([]) List<String> references,

    /// The participant who wrote this reply, sigil on, as spelled in
    /// [references]. Every reply has one; a user's message has none.
    String? author,

    /// The members the room routed this say to, sigils on as typed, in the
    /// order mentioned — the room's own record of who was being spoken to,
    /// not a re-parse of the text. A user's say always has at least one. A
    /// reply's is stamped when
    /// it closes `done` (`TurnEndRecord.addressees`): the members its text
    /// names, its own author never among them.
    @Default([]) List<String> addressees,

    /// The room's Omada state when this turn was opened, written on the
    /// turn's first message by the controller. What sections the thread
    /// holds derives from these stamps. Null on every message that is not a
    /// turn opener, and on every message written before sections existed.
    bool? omadaOn,

    /// True on a say the user spoke in voice mode, whose reply is read aloud:
    /// the projection tells the model so. Null on everything else.
    bool? spoken,

    /// On a [spoken] say handed on by the voice of a live conversation: what
    /// the two said that the agent had not been given, which the projection
    /// puts before it. A field rather than a part, which a paired device on
    /// an older build could not read.
    @JsonKey(includeIfNull: false) List<VoiceExchange>? voiceContext,

    /// Who said a user's message where the user did not. Null on the user's
    /// own and on replies.
    MessageSender? sender,

    /// A reply's context as its last request held it, written on the turn's
    /// close (`TurnEndRecord.context`). Null on a turn that never closed, and
    /// on every reply written before the field existed.
    ContextUsage? context,

    /// Who wrote a reply: the id of the provider it came through (as
    /// `meta.json` and the settings name one) and the model's id, the latest
    /// model call's (`UsageRecord`). Null on a user's message and on every
    /// reply written before the fields existed.
    String? provider,
    String? model,

    /// The tokens the reply took to write, summed over every model call in
    /// it, however its turn ended. Null where no provider said — some local
    /// servers report nothing — rather than a guess.
    int? outputTokens,

    /// A reaction the user took back, and whether that was before its turn
    /// started (`RetractRecord`). Null on everything else.
    Retraction? retraction,
  }) = _Message;

  factory Message.fromJson(Map<String, dynamic> json) =>
      _$MessageFromJson(json);
}

/// What the user said to the voice of a live conversation, and what it said
/// aloud to that. Either is empty where that side said nothing.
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

/// How a reaction was taken back. Either way it is off the message it answered;
/// what differs is whether it was ever said to anyone.
enum Retraction {
  /// Its turn had started, or finished: it stays in what the model reads,
  /// since the reply after it answers it.
  afterItsTurn,

  /// It was still waiting for its turn, which never ran: as far as the model
  /// is concerned it was never said.
  beforeItsTurn,
}

/// Polymorphic part of a message: what the model said, thought, ran, or was
/// handed.
///
/// `responseId` names the provider response a part came out of. A turn is
/// several of them — think, call a tool, think again — and each has to be
/// projected back as one message: a provider handed a reasoning block that
/// outlived the tool call it preceded rejects the turn. Only what a response
/// produces carries one; a result belongs to the call it answers.
@freezed
sealed class MessagePart with _$MessagePart {
  const factory MessagePart.text({required String text, String? responseId}) =
      TextPart;

  /// The model thinking out loud. Kept out of [TextPart] because it is not the
  /// reply: the UI files it under a label and a transcript leaves it out.
  /// [durationMs] is null while it is still being written.
  ///
  /// [signature] is Anthropic's and exists only for it: with thinking enabled
  /// it rejects a tool-use turn whose thinking comes back unsigned, so a
  /// conversation replayed out of the log has to hand the token back. Nothing
  /// else reads it — if `AnthropicClient` stops needing one, this field goes
  /// with it.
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

  /// A command the user ran themselves, by starting a message with `!`. Not a
  /// [ToolCallPart]: no model asked for it, and one reading the conversation
  /// back would find itself having called a tool it never chose.
  ///
  /// [command] is here as well as in the prompt above because the projection
  /// words one message at a time and has no prompt beside it to read.
  /// [cwd] is the directory the run's shell was left in, where the shell is
  /// the chat's own persistent one and reports it. The projection turns the
  /// change in it into the note a later turn reads; see "The projection".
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
  /// and viewable in the app. The [artifactId] is the subdir name; [entryFile]
  /// is the filename the viewer opens; [title] is what the label reads. The
  /// HTML lives on disk, not in the log, so a big artifact does not bloat
  /// `conv.jsonl`.
  const factory MessagePart.artifact({
    required String artifactId,
    required String entryFile,
    required String title,
  }) = ArtifactPart;

  /// A skill the model drafted and packaged for the user to install. The
  /// [installId] names the staged `.skill` package under the chat's directory;
  /// [title] is what the card reads. The name, description and body are read
  /// back from the package on the preview page, not carried on the part. The
  /// package lives on disk, not in the log.
  const factory MessagePart.skillInstall({
    required String installId,
    required String title,
  }) = SkillInstallPart;

  /// The agent asking the user to switch on the integration [integration]
  /// ([label] is its name, kept so a build that does not know the kind can
  /// still say it), for [reason], the agent's words: a card the
  /// user taps to answer, the call having ended the turn. [requestId] is the
  /// request's own. The answer is said as the app's notification, starting a
  /// turn for whoever asked. See "Asking for one" in
  /// `packages/entoli_core/lib/agent/integrations/AGENTS.md`.
  const factory MessagePart.integrationRequest({
    required String requestId,
    required String integration,
    required String label,
    required String reason,
  }) = IntegrationRequestPart;

  /// What says the message it is in answers the integration request
  /// [requestId]: beside the notification's text, which is what the model
  /// reads, so a request is answered once. [author] is the handle of
  /// whoever asked, which routing reads the way it reads a reaction's.
  const factory MessagePart.integrationAnswer({
    required String requestId,
    String? author,

    /// Null for an answer a later build added, which this build reads as
    /// answered with an outcome it cannot name.
    @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)
    IntegrationAnswer? answer,
  }) = IntegrationAnswerPart;

  /// A permission the turn asked for and the answer it got. Not a
  /// [ToolCallPart]: nothing ran because a model chose it, and a model
  /// reading the conversation back would find itself having asked for what
  /// its own gate asked. What the user is shown of a past turn's gating is
  /// the banner and its answer — this is that, recorded. The toolName and
  /// [ToolApproval.argumentsText] word the banner; [answer] is the response
  /// as pressed. The turn-scoped view state carries the live banner; this
  /// part is what a reload draws instead.
  const factory MessagePart.approval({
    required String approvalId,
    required String toolName,
    String? argumentsText,
    @Default([]) List<String> deniedDirs,
    required String answer,
  }) = ApprovalPart;

  /// The instruction files this turn was the first to read into the model's
  /// context — the up-front `AGENTS.md` load, or a nested one a file read
  /// pulled in. One part per first reach, at most: a later turn re-reading
  /// the same file writes nothing, the claim being decided against what the
  /// history already records. The content itself is not here — it rides the
  /// per-turn system message, rewritten every turn — so this is the record
  /// of the read, drawn as an activity label, and never part of what the
  /// conversation says. [notices] records what the budget could not carry
  /// whole, so the label can warn about it; a file skipped outright appears
  /// only there and still counts as unread.
  const factory MessagePart.instructions({
    required List<InstructionRef> files,
    @Default([]) List<InstructionNotice> notices,
  }) = InstructionsPart;

  /// A message the user sent while this turn ran, read by the model at the
  /// step boundary it arrived before. Inside the reply rather than a message
  /// of its own: the turn it steered is one reply, and a message between its
  /// halves would split it in the log. The projection words it as a user
  /// message after the results above it. See "Steering a turn" in
  /// `packages/entoli_core/lib/model/room/AGENTS.md`.
  const factory MessagePart.steer({required Message message}) = SteerPart;

  /// The user reacting to the message [messageId] with [emoji]: the whole of
  /// a user message, and something said like any other, routed to whoever
  /// wrote [messageId]. [author] is its handle where a participant wrote it,
  /// null for the user's own, which Athena answers — kept here since routing
  /// reads the reaction alone.
  /// [excerpt] is the start of what it said: the model is never shown
  /// [messageId], so the excerpt is how it knows which message was reacted
  /// to — any of the thread's, and one a compaction summarized away too.
  /// See "Reactions" in `packages/entoli_core/lib/model/AGENTS.md`.
  const factory MessagePart.reaction({
    required String messageId,
    required String emoji,
    String? author,
    @Default("") String excerpt,
  }) = ReactionPart;

  /// The prompt an MCP server gave for the user's `/server:prompt`, as it
  /// was when they sent it: the model reads [text] in place of what they
  /// typed. Kept, unlike a skill's body, because it is the server's to change
  /// and may not be reachable on a later reading. See "Prompts" in
  /// `packages/entoli_core/lib/agent/mcp/AGENTS.md`.
  const factory MessagePart.mcpPrompt({
    required String server,
    required String prompt,
    required String text,
  }) = McpPromptPart;

  factory MessagePart.fromJson(Map<String, dynamic> json) =>
      _$MessagePartFromJson(json);
}

@freezed
abstract class InstructionRef with _$InstructionRef {
  const factory InstructionRef({
    required String path,
    required InstructionKind kind,
  }) = _InstructionRef;

  factory InstructionRef.fromJson(Map<String, dynamic> json) =>
      _$InstructionRefFromJson(json);
}

@freezed
abstract class ToolCall with _$ToolCall {
  /// [signature] is Gemini's `thought_signature`, the one its OpenAI shape puts
  /// on a tool call: it rejects a replayed call that comes back without it, so
  /// the log keeps it for the projection to hand back. Nothing else reads it.
  const factory ToolCall({
    required String id,
    required String name,
    String? argumentsJson,
    String? argumentsText,
    String? signature,
  }) = _ToolCall;

  factory ToolCall.fromJson(Map<String, dynamic> json) =>
      _$ToolCallFromJson(json);
}

@freezed
abstract class ToolResult with _$ToolResult {
  /// [cwd] is the directory the chat's shell was left in, where the shell is
  /// the persistent one and reports it — the fact a directory move is, rather
  /// than the wording of it. The projection words the change into a note; see
  /// "The projection".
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

    /// Where the whole of [output] was saved because it was too large to
    /// word in full, as the path the model was given: the projection words
    /// the result as a preview of [output] and this path, while [output]
    /// stays the whole of it for the chat to show. Null where it was worded
    /// in full, or where the save failed. See "Tools" in
    /// `packages/entoli_core/lib/agent/AGENTS.md`.
    String? outputFile,

    /// What happened since the last call that the model should hear — a
    /// background job ending — beside the result rather than inside
    /// [output], which for some tools is data a reader parses back.
    @Default([]) List<String> notes,

    /// Whether someone other than the user may have written [output], as a
    /// web page or an email: the projection words it between tags.
    @Default(false) bool untrusted,

    /// What decided this call's fate before it ran, and the tiers that
    /// spoke — a compound covered from two tiers carries both. Null on a
    /// result from before the field existed, and null where nothing stood
    /// in front of the call: the mode's default posture of asking is not a
    /// decision to record, the banner it raises being its own record.
    PermissionSource? decidedBy,
    @Default([]) List<PermissionTier> decidedTier,

    /// What the decider said — the verdict, recorded rather than inferred
    /// from the exit code, which says whether the command ran but not why
    /// it was held.
    PermissionDecision? decided,

    /// What the user is shown of the result beside [output], which is the
    /// model's to read and is all the model reads. Null for most tools.
    ToolCard? card,
  }) = _ToolResult;

  const ToolResult._();

  factory ToolResult.fromJson(Map<String, dynamic> json) =>
      _$ToolResultFromJson(json);

  /// The [card] the user is shown: none for a call that failed.
  ToolCard? get shownCard => returnCode == 0 ? card : null;
}

/// A tool result drawn as a card: [data] is the card's own JSON, drawn by
/// whichever renderer knows [kind]. A build with none for [kind], or for
/// this [version], shows the call's label alone. See "Cards" in
/// `packages/entoli_core/lib/transcript/AGENTS.md`.
@freezed
abstract class ToolCard with _$ToolCard {
  const factory ToolCard({
    required String kind,
    @Default(1) int version,
    required Map<String, dynamic> data,

    /// A skill's card carries its layout XML, so it draws wherever the log
    /// goes, with or without the skill, and as it was when shown.
    String? layout,

    /// And its Lua script where it is dynamic, for the same reason.
    String? script,
  }) = _ToolCard;

  factory ToolCard.fromJson(Map<String, dynamic> json) =>
      _$ToolCardFromJson(json);
}

/// A file the composer is holding, on its way to the chat's `resources/`. Once
/// saved it is a [FilePart] of the message and the bytes are read back from
/// disk, so this is the one shape that carries them around.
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

/// What the composer's `+` button can attach: an image is a file narrowed
/// down to, a photo one the camera takes.
enum AttachmentKind { image, photo, file }

/// A pending tool-call approval surfaced to the UI.
@freezed
abstract class ToolApproval with _$ToolApproval {
  const factory ToolApproval({
    required String id,
    required String toolName,
    String? argumentsJson,

    String? argumentsText,

    /// The directories a re-prompt banner is agreeing to — what the sandbox
    /// refused while the command ran. Empty for an ordinary banner, where an
    /// "always" answer derives a command rule instead.
    @Default([]) List<String> deniedDirs,

    /// Whether the call asks to run outside the sandbox (`bash`'s
    /// `unsandboxed`): its "always" is a no-sandbox rule for the command.
    @Default(false) bool unsandboxed,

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

  /// Allow, and write the rule on the chat's `meta.json` so the same call
  /// runs unasked for the rest of this chat. Read back by the backend as
  /// [allow], the persisted rule being the durable half.
  alwaysAllowChat,

  /// Allow, and write the rule on the project's `project.json`.
  alwaysAllowProject;

  /// Whether the answer grants the call at all, however it persists — the
  /// three are the banner's yes forms, [deny] its only no.
  bool get isAllow =>
      this == allow || this == alwaysAllowChat || this == alwaysAllowProject;
}

/// A model the user can pick in settings.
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

/// A [ModelOption] as it is stored and passed around. The registry keys clients
/// by provider id and two endpoints can offer the same model id, so this is a
/// pair or it is nothing — never one half.
typedef ModelChoice = ({String? providerId, String? modelId});

/// Nothing picked, which a model setting reads as Automatic.
const ModelChoice noModel = (providerId: null, modelId: null);

/// A model setting the user turned off, as it is stored. See "The model catalog" in
/// `packages/entoli_app/lib/ui/widgets/AGENTS.md`.
const ModelChoice modelOff = (providerId: "off", modelId: null);

/// What a message can address, the character that starts one, and the
/// directory the files defining them live in — the app's own are embedded in
/// code (generated from `assets/prompts/` at build time), the user's are under
/// `$ENTOLI_CONFIG/`. A skill's directory holds a `SKILL.md` (and whatever
/// else the skill needs); an agent's holds flat `.md` files.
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

  /// The directory the files defining them live in — and, being one string
  /// for both, the marketplace site's section path too
  /// (`byterepair.github.io/entoli-marketplace/<folder>/index.json`). The site
  /// is laid out to match; renaming either half must rename both.
  final String folder;
}

/// An entry in the composer's `/` or `@` menu — a skill the backend can load,
/// or an agent a message can address. Built from a `PromptDocument`, never
/// deserialized: the file on disk is the persisted form.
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
  /// model, and its tokens added to the others'. One fold for the live reply
  /// and the log's reading of a `UsageRecord`, so the two cannot disagree.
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

  /// The text after the last tool call: the answer, without the narration
  /// between calls. All of it where nothing follows the last call.
  String get finalText {
    final last = parts.lastIndexWhere(
      (p) => p is ToolCallPart || p is ToolResultPart,
    );
    final after = _textOf(parts.skip(last + 1));
    return after.trim().isEmpty ? plainText : after;
  }

  /// Whether [plainText]'s last word is whole: it ends in whitespace, or a
  /// part that is not text follows it. What lets speech say a sentence that
  /// ends the text so far, which may otherwise be `3.` on its way to `3.14`.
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

  /// The MCP server's prompt the user sent, where they sent one.
  McpPromptPart? get mcpPrompt => parts.whereType<McpPromptPart>().firstOrNull;

  /// Results by the call they answer. They arrive as parts of their own, but
  /// a call and its result are one thing that happened.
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
