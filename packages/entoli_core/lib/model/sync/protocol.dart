import "package:freezed_annotation/freezed_annotation.dart";

import "../chat_log.dart";
import "../chat_meta.dart";
import "../models.dart";
import "../project_settings.dart";
import "../sub_agents.dart" show RunningSubAgent;
import "workspace_call.dart";

part "protocol.freezed.dart";
part "protocol.g.dart";

const _noFields = <String, Map<String, Object?>>{};
const _noDynamicFields = <String, Map<String, dynamic>>{};

/// Everything two Entolis say to each other once the channel is up. One
/// sealed union so the dispatcher cannot forget an arm: add a message and
/// every switch over [SyncMessage] stops compiling until it is handled.
///
/// The handshake and the first `hello` exchange stay hand-rolled JSON beside
/// it (`handshake.dart`, `_establish`).
///
/// Commands never travel: a prompt sent from a mirror is *run* on the chat's
/// home device, through the same `LocalChatHost` a local one goes through.
@freezed
sealed class SyncMessage with _$SyncMessage {
  /// The home device's chat list, sent right after `hello` and again
  /// whenever it changes. Whole-list replacement: lists are small, deltas
  /// would be a second truth about what a mirror holds.
  ///
  /// [omadaProjects] names those of the chats' projects with Omada on at the
  /// home device. The default project never is, so a name is enough; a peer
  /// that predates the field sends none, which reads as none on.
  const factory SyncMessage.welcome({
    required List<ChatState> chats,
    @Default(<String>[]) List<String> omadaProjects,
    @Default(<String>[]) List<String> projects,
  }) = SyncWelcome;

  const factory SyncMessage.chatsChanged({
    required List<ChatState> chats,
    @Default(<String>[]) List<String> omadaProjects,
    @Default(<String>[]) List<String> projects,
  }) = SyncChatsChanged;

  /// Subscribe to one of the peer's chats from record [fromLine] on — the
  /// count of records the asking side already holds. Zero is a fresh open.
  /// [sharedHash] is the hash of those, as [SyncCopyRequest]'s is, so that a
  /// log rewritten since is sent whole rather than spliced onto.
  const factory SyncMessage.chatOpen({
    required String chatId,
    @Default(0) int fromLine,
    String? sharedHash,
  }) = SyncChatOpen;

  /// The reply to [SyncChatOpen]: the chat's head, and nothing else. The
  /// records follow in [SyncRecordAppend]s from [fromLine], which is below
  /// the line asked from where those held no longer match, up to
  /// [totalLines]. Both are null from a build before them.
  const factory SyncMessage.chatSnapshot({
    required String chatId,
    required ChatState state,
    @Default(CardStates.none) CardStates cardStates,
    int? fromLine,
    int? totalLines,
  }) = SyncChatSnapshot;

  /// Records for a subscribed chat, in order: the rest of a snapshot, and
  /// then whatever the turn appends as it happens. A snapshot plus these
  /// rebuilds the log exactly.
  const factory SyncMessage.recordAppend({
    required String chatId,
    required List<ChatRecord> records,
  }) = SyncRecordAppend;

  /// Follow the transcript of sub-agent [agentId] — the `task` call that
  /// started it — in a subscribed chat, from record [fromLine] on. Answered
  /// with a [SyncSubAgentAppend] from that line, then one per append while
  /// the sub-agent runs.
  const factory SyncMessage.subAgentOpen({
    required String chatId,
    required String agentId,
    @Default(0) int fromLine,
  }) = SyncSubAgentOpen;

  const factory SyncMessage.subAgentClose({
    required String chatId,
    required String agentId,
  }) = SyncSubAgentClose;

  /// Records of a sub-agent's transcript, numbered from [from] — see
  /// `growTranscript` for what a mirror makes of a number it did not expect.
  const factory SyncMessage.subAgentAppend({
    required String chatId,
    required String agentId,
    required int from,
    required List<ChatRecord> records,
  }) = SyncSubAgentAppend;

  /// The chat's head moved: title, pin, project, TTL anchors. Carries the
  /// whole [ChatState] rather than a field diff — every turn rewrites
  /// updatedAt, so per-field patches would be wrong more often than whole.
  const factory SyncMessage.stateDiff({
    required String chatId,
    required ChatState state,
  }) = SyncStateDiff;

  /// A chat's `sm.json`, whole: it is held under 64 KB.
  const factory SyncMessage.cardStatesPatch({
    required String chatId,
    required CardStates states,
  }) = SyncCardStatesPatch;

  const factory SyncMessage.chatDeleted({required String chatId}) =
      SyncChatDeleted;

  const factory SyncMessage.chatMoved({
    required String chatId,
    String? project,
  }) = SyncChatMoved;

  /// Ask for an attachment's bytes. Correlated by [id], which the chunks
  /// carry back.
  const factory SyncMessage.resourceRequest({
    required String id,
    required String chatId,
    required String resource,
  }) = SyncResourceRequest;

  /// One frame of a resource's bytes, base64. [done] marks the last.
  const factory SyncMessage.resourceChunk({
    required String id,
    required String bytesB64,
    @Default(false) bool done,
  }) = SyncResourceChunk;

  /// Liveness. Fifteen seconds unanswered drops the peer to offline.
  const factory SyncMessage.ping() = SyncPing;

  const factory SyncMessage.pong() = SyncPong;

  /// The user here disconnected: the last message before the link closes,
  /// and what keeps the other device from dialling straight back.
  const factory SyncMessage.disconnect() = SyncDisconnect;

  // ---- Driving a turn from the other end. -------------------------------

  /// The turn-scoped view state a mirror cannot get from the log: whether one
  /// is running, what it is waiting to be allowed or told, the line the
  /// spinner is on, the sub-agents at work (a background one's outliving the
  /// turn), and the says steering it, which are not on the log until read.
  /// Sent whole on every change — it is small, and a diff would be a second
  /// account of what is pending.
  const factory SyncMessage.turnState({
    required String chatId,
    @Default(false) bool running,
    @Default(<ToolApproval>[]) List<ToolApproval> approvals,
    @Default(<SyncAsk>[]) List<SyncAsk> asks,
    String? status,
    String? retry,
    @Default(<RunningSubAgent>[]) List<RunningSubAgent> subAgents,
    @Default(<SyncSteering>[]) List<SyncSteering> steering,

    /// Calls the turn is waiting on that are commands of the chat's own —
    /// blocking jobs, which no log carries: the mirror's card offers Stop and
    /// Run in the background for each.
    @Default(<String>[]) List<String> calls,

    /// The room's floor is held (`ChatViewState.holding`): a compaction runs
    /// and what is said waits for it. An older home device sends none.
    @Default(false) bool holding,
  }) = SyncTurnState;

  /// Answered by a [SyncReply].
  const factory SyncMessage.promptSend({
    required String requestId,
    required String chatId,
    required String text,
    @Default(<SyncFile>[]) List<SyncFile> files,

    /// Said over a running turn: wait for it rather than steer it. An older
    /// home device reads none, and queues as it always did.
    @Default(false) bool queue,
  }) = SyncPromptSend;

  const factory SyncMessage.approvalRespond({
    required String chatId,
    required String approvalId,
    required bool allow,
  }) = SyncApprovalRespond;

  const factory SyncMessage.questionsRespond({
    required String chatId,
    required String requestId,
    required List<String?> answers,
  }) = SyncQuestionsRespond;

  const factory SyncMessage.turnAbort({required String chatId}) = SyncTurnAbort;

  /// Stop the call [callId] the home device's turn is waiting on: a command
  /// running in it, or a sub-agent answering it.
  const factory SyncMessage.callStop({
    required String chatId,
    required String callId,
  }) = SyncCallStop;

  /// Let the call [callId] run on in the background, answered at once.
  const factory SyncMessage.callBackground({
    required String chatId,
    required String callId,
  }) = SyncCallBackground;

  /// Read the say [messageId] steering the home device's turn now rather than
  /// at its next step boundary.
  const factory SyncMessage.steerNow({
    required String chatId,
    required String messageId,
  }) = SyncSteerNow;

  /// Carry on a turn the home device was cut off in.
  const factory SyncMessage.turnResume({required String chatId}) =
      SyncTurnResume;

  // ---- Editing the conversation. ----------------------------------------

  const factory SyncMessage.editResend({
    required String chatId,
    required String messageId,
    required String text,
  }) = SyncEditResend;

  const factory SyncMessage.regenerate({
    required String chatId,
    required String messageId,
  }) = SyncRegenerate;

  /// A reaction to [messageId], by its emoji — or taking it back, where the
  /// message already has it: see `ChatRoom.react`.
  const factory SyncMessage.react({
    required String chatId,
    required String messageId,
    required String emoji,
  }) = SyncReact;

  /// A dynamic card moved to [state], or reset where it is null: see
  /// `ChatRoom.setCardState`.
  const factory SyncMessage.cardState({
    required String chatId,
    required String callId,
    Map<String, dynamic>? state,
  }) = SyncCardState;

  const factory SyncMessage.threadStep({
    required String chatId,
    required String messageId,
    required int step,
  }) = SyncThreadStep;

  const factory SyncMessage.threadDelete({
    required String chatId,
    required String messageId,
  }) = SyncThreadDelete;

  // ---- Writing the chat itself, from any paired device. -----------------
  // Answered by a [SyncReply] carrying [requestId], so the writer tells the
  // answer from the state changes a turn broadcasts. Null where the sender
  // does not wait for one.

  const factory SyncMessage.stateWrite({
    required String chatId,
    required ChatState state,
    @Default(false) bool reanchor,
    String? requestId,
  }) = SyncStateWrite;

  const factory SyncMessage.retitle({
    required String chatId,
    required String title,
    String? requestId,
  }) = SyncRetitle;

  const factory SyncMessage.chatDelete({
    required String chatId,
    String? requestId,
  }) = SyncChatDelete;

  /// Make a chat in [project] and say [text] in it, under [meta] where the
  /// new-chat screen picked settings before there was a chat to hold them.
  /// Answered by a [SyncReply] carrying its id, after the chat list that
  /// names it.
  const factory SyncMessage.chatStart({
    required String requestId,
    String? project,
    required String text,
    ChatMeta? meta,
    @Default(<SyncFile>[]) List<SyncFile> files,
  }) = SyncChatStart;

  /// The answer to a request or a chat write by its [requestId]: [ok] where it
  /// went through, [chatId] the chat a [SyncChatStart] made, and [entries] the
  /// [MemoryEntry] JSON a [SyncMemoryCall] read. [reason] is why the owner
  /// refused, where it says.
  const factory SyncMessage.reply({
    required String requestId,
    @Default(true) bool ok,
    String? chatId,
    @Default(<Map<String, dynamic>>[]) List<Map<String, dynamic>> entries,
    String? reason,
  }) = SyncReply;

  /// Read or change [chatId]'s files on its home device.
  const factory SyncMessage.workspaceCall({
    required String requestId,
    required String chatId,
    required WorkspaceCall request,
  }) = SyncWorkspaceCall;

  /// What a [SyncWorkspaceCall] came to: its [answer], or the [error] that
  /// stopped it. The answer's text, where it has one, is [textBytes] long and
  /// follows as [SyncResourceChunk]s under the call's id, none where that is
  /// nothing.
  const factory SyncMessage.workspaceAnswer({
    required String requestId,
    WorkspaceAnswer? answer,
    int? textBytes,
    String? error,
  }) = SyncWorkspaceAnswer;

  // ---- A chat kept for when its home device is away. --------------------

  /// What the asker added to its copy of [chatId] while the two were apart,
  /// for the home device to merge: the [records] after the first [fromLine]
  /// of its log, which the two share and [sharedHash] proves; the [changes]
  /// to its files, which it asks for as resources; and the title, the pin and
  /// the settings where they moved. [meta] are the copy's chat settings and
  /// [settings] those of the [project] it is in, where there is one: each as
  /// `dataOffer` writes a document's fields, key by key with the stamp it last
  /// changed at, so only the `everyDevice` keys are merged and the later
  /// change wins. Answered by a [SyncCopyIndex]. [byDefault] is whether the
  /// asker keeps a chat that does not say.
  const factory SyncMessage.copyRequest({
    required String requestId,
    required String chatId,
    @Default(false) bool byDefault,
    @Default(0) int fromLine,
    String? sharedHash,
    @Default(<ChatRecord>[]) List<ChatRecord> records,
    @Default(<SyncFileChange>[]) List<SyncFileChange> changes,
    String? title,
    bool? pinned,
    @Default(_noFields) Map<String, Map<String, Object?>> meta,
    String? project,
    @Default(_noFields) Map<String, Map<String, Object?>> settings,
  }) = SyncCopyRequest;

  /// The chat as its home device now has it: its head, its settings and its
  /// project's settings as `dataOffer` writes a document's fields, its
  /// [records] from the line asked from, and its files by their hashes. No
  /// [state] is a chat not to be kept. Not [ok] is a home device that could
  /// not do it now, which a [SyncCopyStale] follows where it will be able to;
  /// with [resend], one whose log does not begin as the copy's. [refused] are
  /// the copy's files it could not write, which stay the copy's own.
  /// [instructions] are the project's, empty where it has none; a build from
  /// before them sends none, which is not knowing. [sizes] are the files' in
  /// bytes, which a build from before them does not send either.
  const factory SyncMessage.copyIndex({
    required String requestId,
    @Default(true) bool ok,
    @Default(false) bool resend,
    ChatState? state,
    @Default(_noFields) Map<String, Map<String, Object?>> meta,
    @Default(_noFields) Map<String, Map<String, Object?>> settings,
    String? instructions,
    @Default(<ChatRecord>[]) List<ChatRecord> records,
    @Default(<String, String>{}) Map<String, String> files,
    @Default(<String, int>{}) Map<String, int> sizes,
    @Default(<String>[]) List<String> refused,
  }) = SyncCopyIndex;

  /// The home device's chat has moved on from the peer's copy of it.
  const factory SyncMessage.copyStale({required String chatId}) = SyncCopyStale;

  // ---- A project on the home device, read only while it is open. --------

  /// Follow [project]'s settings until [SyncProjectClose]. Null is the home
  /// device's default project.
  const factory SyncMessage.projectOpen({String? project}) = SyncProjectOpen;

  const factory SyncMessage.projectClose({String? project}) = SyncProjectClose;

  /// [project] is followed: on open and on every change to what the device
  /// keeps of it that is not a settings document. Its settings travel as a
  /// `dataOffer` of the `projectSettings` namespace. [sandboxed] is whether
  /// the home device's driver enforces the sandbox; a build from before it
  /// sends none, which is not knowing.
  const factory SyncMessage.projectSnapshot({
    String? project,
    bool? sandboxed,
  }) = SyncProjectSnapshot;

  /// [project]'s skills and agents, after the first snapshot and on every
  /// change to them: [PromptDocument] JSON.
  const factory SyncMessage.projectPrompts({
    String? project,
    required List<Map<String, dynamic>> documents,
  }) = SyncProjectPrompts;

  /// What a mirror's setup card for MCP server [server] took for chat
  /// [chatId]: [values] for its secrets by name, or [tokens], a sign-in made
  /// on the mirror, encoded. Answered by a [SyncReply] whose one entry says
  /// whether the server then asks for a sign-in (`signIn`).
  const factory SyncMessage.mcpSetup({
    required String requestId,
    required String chatId,
    required String server,
    @Default(<String, String>{}) Map<String, String> values,
    String? tokens,
  }) = SyncMcpSetup;

  /// Read or change [project]'s memories: [op] is `list`, `search` (by
  /// [text]), `add` ([text]), `pin`, `unpin` or `delete` ([id]). Answered by
  /// a [SyncReply] with what a list or the search reads after it.
  const factory SyncMessage.memoryCall({
    required String requestId,
    String? project,
    required String op,
    String? id,
    String? text,
  }) = SyncMemoryCall;

  /// The two below are answered by a [SyncReply]. A project's settings are
  /// written as `dataWrite`s of its `projectSettings` document, like any
  /// other document's.

  /// [settings] are the new project's, written with it.
  const factory SyncMessage.projectCreate({
    required String requestId,
    required String name,
    ProjectSettings? settings,
  }) = SyncProjectCreate;

  const factory SyncMessage.projectDelete({
    required String requestId,
    required String name,
  }) = SyncProjectDelete;

  // ---- Settings documents, every namespace the same way. ----------------

  /// One document as this device has it, sent on connecting and on every
  /// change, for the peer to merge with its own and answer with what the two
  /// now hold. The document is the sender's, and on a [reply] the receiver's;
  /// [namespace] is what kind of document it is (`settings`,
  /// `projectSettings`, `chatMeta`), within [project] and [chat] where it has
  /// them. [fields] are by key, each
  /// its value and the stamp it last changed at; a key the sender does not
  /// hold is absent, and a null value is one cleared at its stamp. [reply] is
  /// true on the answer, which holds the merged fields. [precedence], on the
  /// app's `settings` only, is this device's choice of who wins a conflict
  /// (the two devices' later choice is both's), null where none has been made.
  /// [id] names an app `settings` offer, and a reply carries the id of the
  /// offer it answers: a reply to an offer a reconnect superseded is not
  /// merged against the one sent since.
  const factory SyncMessage.dataOffer({
    required String namespace,
    String? project,
    String? chat,
    @Default(_noDynamicFields) Map<String, Map<String, dynamic>> fields,
    Map<String, dynamic>? precedence,
    @Default(false) bool reply,
    String? id,
  }) = SyncDataOffer;

  /// A peer's write to the receiver's document: [fields] are the keys
  /// it sets, the shape an offer's are, each key's new wire value under `v`
  /// and, under `at`/`by`, the stamp the sender read it at. The owner applies
  /// them whole or refuses them whole, stamped with its own clock. Answered by
  /// a [SyncReply] carrying [requestId].
  const factory SyncMessage.dataWrite({
    required String requestId,
    required String namespace,
    String? project,
    String? chat,
    @Default(_noDynamicFields) Map<String, Map<String, dynamic>> fields,
  }) = SyncDataWrite;

  factory SyncMessage.fromJson(Map<String, dynamic> json) =>
      _$SyncMessageFromJson(json);
}

/// An attachment sent with a prompt. Inline: the framing splits a message of
/// any size, and the liveness check counts its pieces.
@freezed
abstract class SyncFile with _$SyncFile {
  const factory SyncFile({
    required String bytesB64,
    required String filename,
    required String mimeType,
  }) = _SyncFile;

  factory SyncFile.fromJson(Map<String, dynamic> json) =>
      _$SyncFileFromJson(json);
}

/// One `ask_user` call on the wire. The questions themselves are not sent:
/// they are read out of the call's arguments by `askQuestionsFrom`, which is
/// what the home device did with the same string — so a mirror renders the
/// panel from the model's own words rather than from a second encoding of
/// them.
@freezed
abstract class SyncAsk with _$SyncAsk {
  const factory SyncAsk({required String id, String? argumentsJson}) = _SyncAsk;

  factory SyncAsk.fromJson(Map<String, dynamic> json) =>
      _$SyncAskFromJson(json);
}

/// A say steering the home device's turn, as the tray draws it: the id a verb
/// names and what it says. It is not on the log until the turn reads it, so
/// nothing else would carry it to a mirror.
@freezed
abstract class SyncSteering with _$SyncSteering {
  const factory SyncSteering({required String id, required String text}) =
      _SyncSteering;

  factory SyncSteering.fromJson(Map<String, dynamic> json) =>
      _$SyncSteeringFromJson(json);
}

/// A file of a kept copy changed while its devices were apart: its hash when
/// they last agreed and its hash now, null where there was or is none.
@freezed
abstract class SyncFileChange with _$SyncFileChange {
  const factory SyncFileChange({
    required String path,
    String? was,
    String? now,
  }) = _SyncFileChange;

  factory SyncFileChange.fromJson(Map<String, dynamic> json) =>
      _$SyncFileChangeFromJson(json);
}
