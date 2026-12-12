import "dart:async";

import "package:entoli_core/model/chat_log.dart" show ChatRecord;
import "package:entoli_core/model/sub_agent_log.dart"
    show SubAgentAppend, growTranscript;
import "package:entoli_core/model/sync/protocol.dart";

import "follows.dart";
import "paired_chats.dart";
import "peers.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A sub-agent's transcript followed from a device mirroring its chat, both
/// ends: the mirror asking from the line it holds and growing what it has,
/// and the home device sending every append to those following it.
class SubAgentTranscripts implements SyncFeature {
  SubAgentTranscripts(this._host, this._chats);

  final SyncHost _host;
  final PairedChats _chats;

  late final _follows = Follows<(String, String)>(
    (peer, key) => _open(peer, key.$1, key.$2),
  );

  final _updates =
      StreamController<({String chatId, String callId})>.broadcast();

  /// A followed transcript moved. Its own stream rather than the mirrors',
  /// which replays the whole conversation per event.
  Stream<({String chatId, String callId})> get updates => _updates.stream;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case final SyncSubAgentOpen open:
        await _serveOpen(peer, open);
      case final SyncSubAgentClose close:
        _serveClose(peer, close);
      case final SyncSubAgentAppend append:
        _onAppend(peer, append);
      default:
        throw ArgumentError.value(message, "message", "not a transcript's");
    }
  }

  // ---------------------------------------------------------- the mirror

  /// Null until it has been followed and answered.
  List<ChatRecord>? recordsOf(String chatId, String callId) =>
      _chats[chatId]?.subAgents[callId];

  void follow(String chatId, String callId) =>
      _follows.follow((chatId, callId), _chats.hostOf(chatId));

  /// Unlike a chat, said to the home device: a running sub-agent appends
  /// every second, to a drawer nobody has open any more.
  void unfollow(String chatId, String callId) {
    _follows.unfollow((chatId, callId));
    unawaited(
      _chats
          .hostOf(chatId)
          ?.send(SyncMessage.subAgentClose(chatId: chatId, callId: callId)),
    );
  }

  /// After the chats in [reopened]: the home device takes a sub-agent's open
  /// only from a peer already following its chat.
  void onChatsReopened(LivePeer peer, Set<String> reopened) =>
      _follows.reopen(peer, (key) => reopened.contains(key.$1));

  void _open(LivePeer peer, String chatId, String callId) => unawaited(
    peer.send(
      SyncMessage.subAgentOpen(
        chatId: chatId,
        callId: callId,
        fromLine: recordsOf(chatId, callId)?.length ?? 0,
      ),
    ),
  );

  /// A gap is records missed — an append that crossed the open — so the
  /// transcript is asked for again from what is held.
  void _onAppend(LivePeer peer, SyncSubAgentAppend append) {
    final SyncSubAgentAppend(:chatId, :callId) = append;
    final mirror = _chats[chatId];
    if (mirror == null || mirror.peerId != peer.deviceId) return;
    if (!_follows.contains((chatId, callId))) return;
    final grown = growTranscript(
      mirror.subAgents[callId] ?? const [],
      append.from,
      append.records,
    );
    if (grown == null) {
      _open(peer, chatId, callId);
      return;
    }
    mirror.subAgents[callId] = grown;
    if (!_updates.isClosed) {
      _updates.add((chatId: chatId, callId: callId));
    }
  }

  // ------------------------------------------------------- the home device

  /// From a peer following the chat. The follow goes in before the read, so
  /// an append landing during it arrives twice rather than not at all — the
  /// numbering drops the second copy.
  Future<void> _serveOpen(LivePeer peer, SyncSubAgentOpen open) async {
    final repo = _host.repo;
    final SyncSubAgentOpen(:chatId, :callId, :fromLine) = open;
    if (repo == null || !peer.subscriptions.contains(chatId)) return;
    peer.subAgentFollows.add((chatId, callId));
    final records = await repo.subAgentRecords(chatId, callId);
    await peer.send(
      SyncMessage.subAgentAppend(
        chatId: chatId,
        callId: callId,
        from: fromLine,
        records: fromLine < records.length
            ? records.sublist(fromLine)
            : const [],
      ),
    );
  }

  void _serveClose(LivePeer peer, SyncSubAgentClose close) =>
      peer.subAgentFollows.remove((close.chatId, close.callId));

  /// A running sub-agent's appends, to the peers following its transcript.
  void heard(SubAgentAppend append) {
    final message = SyncMessage.subAgentAppend(
      chatId: append.chatId,
      callId: append.callId,
      from: append.from,
      records: append.records,
    );
    for (final peer in _host.peers.live) {
      if (peer.subAgentFollows.contains((append.chatId, append.callId))) {
        unawaited(peer.send(message));
      }
    }
  }

  Future<void> dispose() async {
    _follows.clear();
    await _updates.close();
  }
}
