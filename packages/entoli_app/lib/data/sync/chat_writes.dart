import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show Chat, ChatState, ChatStateWithoutDraft;
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "paired_chats.dart";
import "peers.dart";
import "remote_turns.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A mirrored chat read and written as the repository reads and writes one
/// of its own, both ends: the mirror sending each write home and waiting for
/// its echo, and the home device running it through its own repository.
class ChatWrites implements RemoteChats, SyncFeature {
  ChatWrites(this._host, this._chats);

  final SyncHost _host;
  final PairedChats _chats;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) => switch (message) {
    final SyncStateWrite write => _serveStateWrite(peer, write),
    final SyncMetaWrite write => _serveMetaWrite(peer, write),
    final SyncRetitle retitle => _serveRetitle(peer, retitle),
    final SyncChatDelete delete => _serveDelete(peer, delete),
    _ => throw ArgumentError.value(message, "message", "not a chat write"),
  };

  // ---------------------------------------------------------- the mirror

  @override
  ChatState? stateOf(String chatId) => _chats.mirrorInUse(chatId)?.state;

  @override
  Chat? chatOf(String chatId) => _chats.mirrorInUse(chatId)?.chat;

  @override
  // A copy: the settings page edits what it is given in place.
  ChatMeta? metaOf(String chatId) => _chats.mirrorInUse(chatId)?.meta.copy();

  @override
  Future<ChatState> saveState(ChatState state, {required bool reanchor}) async {
    await _write(
      state.id,
      SyncMessage.stateWrite(
        chatId: state.id,
        state: state.withoutDraft,
        reanchor: reanchor,
      ),
      (m) => m is SyncStateDiff && m.chatId == state.id,
    );
    return _chats[state.id]?.state ?? state;
  }

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) => _write(
    chatId,
    SyncMessage.metaWrite(chatId: chatId, meta: meta),
    (m) => m is SyncMetaPatch && m.chatId == chatId,
  );

  @override
  Future<void> retitle(String chatId, String title) => _write(
    chatId,
    SyncMessage.retitle(chatId: chatId, title: title),
    (m) => m is SyncStateDiff && m.chatId == chatId,
  );

  @override
  Future<void> delete(String chatId) => _write(
    chatId,
    SyncMessage.chatDelete(chatId: chatId),
    (m) => m is SyncChatDeleted && m.chatId == chatId,
  );

  /// Returns once the message saying it landed is back, so whoever awaits it
  /// draws the result rather than what was asked for. A home device gone or
  /// silent ends the wait unwritten.
  Future<void> _write(
    String chatId,
    SyncMessage message,
    bool Function(SyncMessage) echo,
  ) => _host.requests.send(_chats.hostOf(chatId), chatId, message, echo);

  // ------------------------------------------------------- the home device
  // A paired device is the user's own, so no lock for these.

  /// The id and where the chat is are this device's: a move is not a state
  /// write.
  Future<void> _serveStateWrite(LivePeer peer, SyncStateWrite write) => _serve(
    peer,
    write.chatId,
    (turns, current) => turns.saveState(
      write.chatId,
      write.state.copyWith(id: write.chatId, project: current.project),
      reanchor: write.reanchor,
    ),
  );

  Future<void> _serveMetaWrite(LivePeer peer, SyncMetaWrite write) => _serve(
    peer,
    write.chatId,
    (turns, _) => turns.saveMeta(write.chatId, write.meta),
  );

  Future<void> _serveRetitle(LivePeer peer, SyncRetitle retitle) => _serve(
    peer,
    retitle.chatId,
    (turns, _) => turns.retitle(retitle.chatId, retitle.title),
  );

  /// Unanswered: the deletion reaches every peer as `chatDeleted`.
  Future<void> _serveDelete(LivePeer peer, SyncChatDelete delete) async {
    if (await _ours(delete.chatId) != null) {
      await _host.turns?.delete(delete.chatId);
    }
  }

  Future<void> _serve(
    LivePeer peer,
    String chatId,
    Future<void> Function(RemoteTurns turns, ChatState current) write,
  ) async {
    final current = await _ours(chatId);
    if (current == null) return;
    final turns = _host.turns;
    if (turns != null) await write(turns, current);
    await _answerWriter(peer, chatId);
  }

  /// [chatId]'s head where it is one of this device's chats: a write naming
  /// any other id would otherwise create one.
  Future<ChatState?> _ours(String chatId) async {
    final state = await _host.repo?.loadState(chatId);
    // A copy kept of another device's chat is that device's.
    if (state == null || isOfflineProject(state.project)) {
      logFailure("sync", "a peer wrote to $chatId, not on this device");
      return null;
    }
    return state;
  }

  /// A writer following the chat heard the write as a subscriber; one that
  /// is not — a rename from the sidebar — is told here, or it waits on an
  /// echo that never comes.
  Future<void> _answerWriter(LivePeer peer, String chatId) async {
    final repo = _host.repo;
    if (repo == null || peer.subscriptions.contains(chatId)) return;
    final (state, meta) = await (
      repo.loadState(chatId),
      repo.loadMeta(chatId),
    ).wait;
    if (state == null) return;
    await peer.send(SyncMessage.metaPatch(chatId: chatId, meta: meta));
    await peer.send(
      SyncMessage.stateDiff(chatId: chatId, state: state.withoutDraft),
    );
  }
}
