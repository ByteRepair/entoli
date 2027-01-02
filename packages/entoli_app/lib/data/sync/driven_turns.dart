import "dart:async";
import "dart:convert";

import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart" show Attachment, ToolApproval;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/sub_agents.dart" show RunningSubAgent;
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/data_merge.dart"
    show documentOf, everyDeviceFields;
import "package:entoli_core/model/sync/protocol.dart";

import "paired_chats.dart";
import "peers.dart";
import "remote_turns.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A turn driven from a device mirroring its chat, both ends: the mirror
/// asking — a prompt, an approval, an answer, an edit — and the home device
/// running it through its own controller and saying how the turn stands.
class DrivenTurns implements SyncFeature {
  DrivenTurns(this._host, this._chats);

  final SyncHost _host;
  final PairedChats _chats;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case final SyncPromptSend send:
        await _servePrompt(peer, send);
      case final SyncChatStart start:
        await _serveChatStart(peer, start);
      case final SyncTurnState turn:
        _onTurnState(peer, turn);
      case final SyncMcpSetup setup:
        // Not awaited: it may connect to the server, which would hold up
        // whatever the peer sent next.
        unawaited(_serveMcpSetup(peer, setup));
      default:
        _serveVerb(peer, message);
    }
  }

  // ---------------------------------------------------------- the mirror

  /// Null where the home device is away or did not answer.
  Future<SyncReply?> prompt(
    String chatId,
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) => _host.requests.reply(
    _chats.hostOf(chatId),
    "a prompt in $chatId",
    (id) => SyncMessage.promptSend(
      requestId: id,
      chatId: chatId,
      text: text,
      files: _files(attachments),
      queue: queue,
    ),
  );

  /// A chat in a paired device's [project], started there with [text] and
  /// [meta]'s settings. The reply carries its id once that device has listed
  /// it; null where the device is away or did not answer.
  Future<SyncReply?> startChat(
    ProjectRef project,
    String text, {
    ChatMeta? meta,
    List<Attachment> attachments = const [],
  }) => _host.requests.reply(
    _host.peers[project.device!],
    "a chat in ${project.project}",
    (id) => SyncMessage.chatStart(
      requestId: id,
      project: project.project,
      text: text,
      // What the chat is made with: the asker's whole meta, which the home
      // device keeps to the settings the two share.
      meta: meta,
      files: _files(attachments),
    ),
  );

  /// What a setup card for MCP server [server] took, kept on [chatId]'s
  /// home device: whether the server then asks for a sign-in. Throws where
  /// the device is away or refused it.
  Future<bool> setUpMcp(
    String chatId,
    String server, {
    Map<String, String> values = const {},
    String? tokens,
  }) async {
    final reply = await _host.requests.reply(
      _chats.hostOf(chatId),
      "an MCP setup in $chatId",
      (id) => SyncMessage.mcpSetup(
        requestId: id,
        chatId: chatId,
        server: server,
        values: values,
        tokens: tokens,
      ),
    );
    if (reply == null || !reply.ok) {
      throw const McpSetupError(McpSetupFailure.notKept);
    }
    return reply.entries.firstOrNull?["signIn"] == true;
  }

  // The verbs a turn takes with no answer.

  Future<void> resume(String chatId) =>
      _drive(chatId, SyncMessage.turnResume(chatId: chatId));

  Future<void> abort(String chatId) =>
      _drive(chatId, SyncMessage.turnAbort(chatId: chatId));

  Future<void> stopCall(String chatId, String callId) =>
      _drive(chatId, SyncMessage.callStop(chatId: chatId, callId: callId));

  Future<void> backgroundCall(String chatId, String callId) => _drive(
    chatId,
    SyncMessage.callBackground(chatId: chatId, callId: callId),
  );

  Future<void> steerNow(String chatId, String messageId) => _drive(
    chatId,
    SyncMessage.steerNow(chatId: chatId, messageId: messageId),
  );

  Future<void> approve(String chatId, String approvalId, bool allow) => _drive(
    chatId,
    SyncMessage.approvalRespond(
      chatId: chatId,
      approvalId: approvalId,
      allow: allow,
    ),
  );

  Future<void> answer(String chatId, String requestId, List<String?> answers) =>
      _drive(
        chatId,
        SyncMessage.questionsRespond(
          chatId: chatId,
          requestId: requestId,
          answers: answers,
        ),
      );

  Future<void> edit(String chatId, String messageId, String text) => _drive(
    chatId,
    SyncMessage.editResend(chatId: chatId, messageId: messageId, text: text),
  );

  Future<void> regenerate(String chatId, String messageId) => _drive(
    chatId,
    SyncMessage.regenerate(chatId: chatId, messageId: messageId),
  );

  Future<void> react(String chatId, String messageId, String emoji) => _drive(
    chatId,
    SyncMessage.react(chatId: chatId, messageId: messageId, emoji: emoji),
  );

  Future<void> setCardState(
    String chatId,
    String callId,
    Map<String, dynamic>? state,
  ) => _drive(
    chatId,
    SyncMessage.cardState(chatId: chatId, callId: callId, state: state),
  );

  Future<void> stepThread(String chatId, String messageId, int step) => _drive(
    chatId,
    SyncMessage.threadStep(chatId: chatId, messageId: messageId, step: step),
  );

  Future<void> deleteThread(String chatId, String messageId) => _drive(
    chatId,
    SyncMessage.threadDelete(chatId: chatId, messageId: messageId),
  );

  Future<void> _drive(String chatId, SyncMessage verb) async =>
      _chats.hostOf(chatId)?.send(verb);

  void _onTurnState(LivePeer peer, SyncTurnState turn) => _chats.change(
    peer.deviceId,
    turn.chatId,
    (mirror) => mirror
      ..running = turn.running
      ..holding = turn.holding
      ..approvals = turn.approvals
      ..asks = turn.asks
      ..status = turn.status
      ..retry = turn.retry
      ..runningSubAgents = turn.subAgents
      ..steering = turn.steering
      ..calls = turn.calls,
  );

  // ------------------------------------------------------- the home device

  Future<void> _servePrompt(LivePeer peer, SyncPromptSend send) async {
    final turns = _host.turns;
    final ok = turns != null && _follows(peer, send.chatId);
    if (ok) {
      turns.prompt(
        send.chatId,
        send.text,
        attachments: _attachments(send.files),
        queue: send.queue,
      );
    }
    await peer.send(SyncMessage.reply(requestId: send.requestId, ok: ok));
  }

  Future<void> _serveMcpSetup(LivePeer peer, SyncMcpSetup setup) async {
    final turns = _host.turns;
    bool? signIn;
    try {
      if (turns != null && _follows(peer, setup.chatId)) {
        signIn = await turns.setUpMcp(
          setup.chatId,
          setup.server,
          values: setup.values,
          tokens: setup.tokens,
        );
      }
    } on Object catch (e) {
      logFailure("sync", "MCP setup in ${setup.chatId}: $e");
    }
    await peer.send(
      SyncMessage.reply(
        requestId: setup.requestId,
        ok: signIn != null,
        entries: [
          if (signIn != null) {"signIn": signIn},
        ],
      ),
    );
  }

  Future<void> _serveChatStart(LivePeer peer, SyncChatStart start) async {
    final turns = _host.turns;
    String? chatId;
    if (turns != null && await _host.isProject(start.project)) {
      // A chat is made with the two devices' one value each; the asker's
      // sandbox and approval settings stay the asker's own.
      final asked = start.meta;
      final meta = asked == null
          ? null
          : ChatMeta.of(
              documentOf(
                everyDeviceFields(asked.doc, app: turns.appSettings.doc),
              ),
            );
      chatId = await turns.startChat(start.project, meta: meta);
      // Listed before it is answered, so the asker has the mirror to open.
      await _host.listing.announce();
      turns.prompt(chatId, start.text, attachments: _attachments(start.files));
    }
    await peer.send(
      SyncMessage.reply(
        requestId: start.requestId,
        ok: chatId != null,
        chatId: chatId,
      ),
    );
  }

  /// A verb from [peer], taken where it follows the chat: a paired device is
  /// the user's own, so that is all it takes, and an id it was never shown
  /// names nothing to drive.
  void _serveVerb(LivePeer peer, SyncMessage verb) {
    final (chatId, act) = switch (verb) {
      SyncTurnResume(:final chatId) => (
        chatId,
        (RemoteTurns t) => t.resume(chatId),
      ),
      SyncTurnAbort(:final chatId) => (
        chatId,
        (RemoteTurns t) => t.abort(chatId),
      ),
      SyncCallStop(:final chatId, :final callId) => (
        chatId,
        (RemoteTurns t) => t.stopCall(chatId, callId),
      ),
      SyncCallBackground(:final chatId, :final callId) => (
        chatId,
        (RemoteTurns t) => t.backgroundCall(chatId, callId),
      ),
      SyncSteerNow(:final chatId, :final messageId) => (
        chatId,
        (RemoteTurns t) => t.steerNow(chatId, messageId),
      ),
      SyncApprovalRespond(:final chatId, :final approvalId, :final allow) => (
        chatId,
        (RemoteTurns t) => t.approve(chatId, approvalId, allow),
      ),
      SyncQuestionsRespond(:final chatId, :final requestId, :final answers) => (
        chatId,
        (RemoteTurns t) => t.answer(chatId, requestId, answers),
      ),
      SyncEditResend(:final chatId, :final messageId, :final text) => (
        chatId,
        (RemoteTurns t) => t.editResend(chatId, messageId, text),
      ),
      SyncRegenerate(:final chatId, :final messageId) => (
        chatId,
        (RemoteTurns t) => t.regenerate(chatId, messageId),
      ),
      SyncReact(:final chatId, :final messageId, :final emoji) => (
        chatId,
        (RemoteTurns t) => t.react(chatId, messageId, emoji),
      ),
      SyncCardState(:final chatId, :final callId, :final state) => (
        chatId,
        (RemoteTurns t) => t.setCardState(chatId, callId, state),
      ),
      SyncThreadStep(:final chatId, :final messageId, :final step) => (
        chatId,
        (RemoteTurns t) => t.stepThread(chatId, messageId, step),
      ),
      SyncThreadDelete(:final chatId, :final messageId) => (
        chatId,
        (RemoteTurns t) => t.deleteThread(chatId, messageId),
      ),
      _ => throw ArgumentError.value(verb, "verb", "not a turn verb"),
    };
    final turns = _host.turns;
    if (turns != null && _follows(peer, chatId)) act(turns);
  }

  /// The turn as this device's own controller has it, to whoever follows
  /// the chat: none of this is in the log, so nothing else would carry it.
  void publish(
    String chatId, {
    required bool running,
    bool holding = false,
    List<ToolApproval> approvals = const [],
    List<SyncAsk> asks = const [],
    String? status,
    String? retry,
    List<RunningSubAgent> subAgents = const [],
    List<SyncSteering> steering = const [],
    List<String> calls = const [],
  }) => _host.peers.toSubscribers(
    chatId,
    SyncMessage.turnState(
      chatId: chatId,
      running: running,
      holding: holding,
      approvals: approvals,
      asks: asks,
      status: status,
      retry: retry,
      subAgents: subAgents,
      steering: steering,
      calls: calls,
    ),
  );

  bool _follows(LivePeer peer, String chatId) =>
      peer.subscriptions.contains(chatId);

  static List<SyncFile> _files(List<Attachment> attachments) => [
    for (final a in attachments)
      SyncFile(
        bytesB64: base64Encode(a.bytes),
        filename: a.filename,
        mimeType: a.mimeType,
      ),
  ];

  static List<Attachment> _attachments(List<SyncFile> files) => [
    for (final f in files)
      Attachment(
        filename: f.filename,
        mimeType: f.mimeType,
        bytes: base64Decode(f.bytesB64),
      ),
  ];
}
