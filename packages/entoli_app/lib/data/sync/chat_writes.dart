import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show Chat, ChatState, ChatStateWithoutDraft;
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "paired_chats.dart";
import "peers.dart";
import "remote_turns.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A mirrored chat read and written as the repository reads and writes one
/// of its own, both ends: the mirror sending each write home and waiting for
/// its reply, and the home device running it through its own repository.
class ChatWrites implements RemoteChats, SyncFeature {
  ChatWrites(this._host, this._chats, this._data);

  final SyncHost _host;
  final PairedChats _chats;

  /// The store: a chat's settings are a document of its home device's, which
  /// this device keeps a copy of for a mirror.
  final AppData? Function() _data;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) => switch (message) {
    final SyncStateWrite write => _serveStateWrite(peer, write),
    final SyncRetitle retitle => _serveRetitle(peer, retitle),
    final SyncChatDelete delete => _serve(
      peer,
      delete.chatId,
      delete.requestId,
      (turns, _) => turns.delete(delete.chatId),
    ),
    _ => throw ArgumentError.value(message, "message", "not a chat write"),
  };

  // ---------------------------------------------------------- the mirror

  @override
  ChatState? stateOf(String chatId) => _chats.mirrorInUse(chatId)?.state;

  @override
  Chat? chatOf(String chatId) => _chats.mirrorInUse(chatId)?.chat;

  @override
  String? homeOf(String chatId) => _homeOf(chatId)?.deviceId;

  @override
  // A copy: the settings page edits what it is given in place.
  ChatMeta? metaOf(String chatId) {
    final home = _homeOf(chatId);
    final data = _data();
    if (home == null || data == null) return null;
    return SettingsRepo(data)
        .chatAt(
          SettingsOrigin.device(home.deviceId),
          project: home.project,
          chat: chatId,
        )
        .copy();
  }

  /// The device that holds [chatId] and the project it is in there, where
  /// this device is mirroring it now; null for a chat that is not a mirror in
  /// use, whose settings are its copy's own file here.
  ({String deviceId, String? project})? _homeOf(String chatId) {
    if (_chats.mirrorInUse(chatId) case final mirror?) {
      return (deviceId: mirror.peerId, project: mirror.state.project);
    }
    return null;
  }

  @override
  Future<ChatState> saveState(ChatState state, {required bool reanchor}) async {
    await _write(
      state.id,
      (requestId) => SyncMessage.stateWrite(
        chatId: state.id,
        state: state.withoutDraft,
        reanchor: reanchor,
        requestId: requestId,
      ),
    );
    return _chats[state.id]?.state ?? state;
  }

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) async {
    final home = _homeOf(chatId);
    final data = _data();
    if (home == null || data == null) return;
    final name = _chats.deviceNameOf(chatId) ?? "The chat's device";
    if (_chats.hostOf(chatId) == null) {
      throw RemoteWriteFailed("$name did not answer.");
    }
    final refused = await SettingsRepo(data).writeAll(
      meta.doc,
      SettingAddress.chat(
        SettingsOrigin.device(home.deviceId),
        chatId,
        project: home.project,
      ),
    );
    if (refused != null) {
      throw RemoteWriteFailed("$name refused the change: $refused.");
    }
  }

  @override
  Future<void> retitle(String chatId, String title) => _write(
    chatId,
    (requestId) =>
        SyncMessage.retitle(chatId: chatId, title: title, requestId: requestId),
  );

  @override
  Future<void> delete(String chatId) => _write(
    chatId,
    (requestId) => SyncMessage.chatDelete(chatId: chatId, requestId: requestId),
  );

  /// Returns once the reply carrying the write's id is back, which the home
  /// device sends after the state, meta or deletion the write caused, so
  /// whoever awaits it draws the result rather than what was asked for. A
  /// home device gone, silent, or refusing the write throws, so the page says
  /// so instead of acting as if it landed.
  Future<void> _write(
    String chatId,
    SyncMessage Function(String requestId) message,
  ) async {
    final reply = await _host.requests.reply(
      _chats.hostOf(chatId),
      chatId,
      message,
    );
    String name() => _chats.deviceNameOf(chatId) ?? "The chat's device";
    if (reply == null) throw RemoteWriteFailed("${name()} did not answer.");
    if (!reply.ok) throw RemoteWriteFailed("${name()} refused the change.");
  }

  // ------------------------------------------------------- the home device
  // A paired device is the user's own, so no lock for these.

  /// The id and where the chat is are this device's: a move is not a state
  /// write.
  Future<void> _serveStateWrite(LivePeer peer, SyncStateWrite write) => _serve(
    peer,
    write.chatId,
    write.requestId,
    (turns, current) => turns.saveState(
      write.chatId,
      write.state.copyWith(id: write.chatId, project: current.project),
      reanchor: write.reanchor,
    ),
  );

  Future<void> _serveRetitle(LivePeer peer, SyncRetitle retitle) => _serve(
    peer,
    retitle.chatId,
    retitle.requestId,
    (turns, _) => turns.retitle(retitle.chatId, retitle.title),
  );

  Future<void> _serve(
    LivePeer peer,
    String chatId,
    String? requestId,
    Future<void> Function(RemoteTurns turns, ChatState current) write,
  ) async {
    final current = await _ours(chatId);
    final turns = _host.turns;
    if (current == null || turns == null) {
      await _reply(peer, requestId, ok: false);
      return;
    }
    try {
      await write(turns, current);
    } catch (error) {
      logFailure("sync", "a peer's write to $chatId failed", error);
      await _reply(peer, requestId, ok: false);
      return;
    }
    await _answerWriter(peer, chatId);
    await _reply(peer, requestId);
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

  /// A writer is told the chat's settings, and one that does not follow it
  /// gets no broadcast either, so its head is sent here, before the reply
  /// that answers it.
  Future<void> _answerWriter(LivePeer peer, String chatId) async {
    final repo = _host.repo;
    if (repo == null) return;
    final state = await repo.loadState(chatId);
    if (state == null) return;
    try {
      await repo.publishContextWindows(chatId);
    } catch (e) {
      logFailure("sync", "$chatId's model windows were not kept", e);
    }
    await _host.shareSettings?.call(
      peer.deviceId,
      SettingAddress.chat(SettingsOrigin.here, chatId, project: state.project),
    );
    if (peer.subscriptions.contains(chatId)) return;
    await peer.send(
      SyncMessage.stateDiff(chatId: chatId, state: state.withoutDraft),
    );
  }

  /// Answers the write once the state, meta or deletion it caused has gone
  /// out. The repository reports a change from a microtask of its own, so
  /// yielding lets that broadcast reach the channel before this reply.
  Future<void> _reply(
    LivePeer peer,
    String? requestId, {
    bool ok = true,
  }) async {
    if (requestId == null) return;
    await Future<void>.delayed(Duration.zero);
    await peer.send(SyncMessage.reply(requestId: requestId, ok: ok));
  }
}
