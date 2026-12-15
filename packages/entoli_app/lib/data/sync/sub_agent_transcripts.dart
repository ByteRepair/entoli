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
      StreamController<({String chatId, String agentId})>.broadcast();

  /// A followed transcript moved. Its own stream rather than the mirrors',
  /// which replays the whole conversation per event.
  Stream<({String chatId, String agentId})> get updates => _updates.stream;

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
  List<ChatRecord>? recordsOf(String chatId, String agentId) =>
      _chats[chatId]?.subAgents[agentId];

  void follow(String chatId, String agentId) =>
      _follows.follow((chatId, agentId), _chats.hostOf(chatId));

  /// Unlike a chat, said to the home device: a running sub-agent appends
  /// every second, to a drawer nobody has open any more.
  void unfollow(String chatId, String agentId) {
    _follows.unfollow((chatId, agentId));
    unawaited(
      _chats
          .hostOf(chatId)
          ?.send(SyncMessage.subAgentClose(chatId: chatId, agentId: agentId)),
    );
  }

  /// After the chats in [reopened]: the home device takes a sub-agent's open
  /// only from a peer already following its chat.
  void onChatsReopened(LivePeer peer, Set<String> reopened) =>
      _follows.reopen(peer, (key) => reopened.contains(key.$1));

  void _open(LivePeer peer, String chatId, String agentId) => unawaited(
    peer.send(
      SyncMessage.subAgentOpen(
        chatId: chatId,
        agentId: agentId,
        fromLine: recordsOf(chatId, agentId)?.length ?? 0,
      ),
    ),
  );

  /// A gap is records missed — an append that crossed the open — so the
  /// transcript is asked for again from what is held.
  void _onAppend(LivePeer peer, SyncSubAgentAppend append) {
    final SyncSubAgentAppend(:chatId, :agentId) = append;
    final mirror = _chats[chatId];
    if (mirror == null || mirror.peerId != peer.deviceId) return;
    if (!_follows.contains((chatId, agentId))) return;
    final grown = growTranscript(
      mirror.subAgents[agentId] ?? const [],
      append.from,
      append.records,
    );
    if (grown == null) {
      _open(peer, chatId, agentId);
      return;
    }
    mirror.subAgents[agentId] = grown;
    if (!_updates.isClosed) {
      _updates.add((chatId: chatId, agentId: agentId));
    }
  }

  // ------------------------------------------------------- the home device

  /// From a peer following the chat. The follow goes in before the read, so
  /// an append landing during it arrives twice rather than not at all — the
  /// numbering drops the second copy.
  Future<void> _serveOpen(LivePeer peer, SyncSubAgentOpen open) async {
    final repo = _host.repo;
    final SyncSubAgentOpen(:chatId, :agentId, :fromLine) = open;
    if (repo == null || !peer.subscriptions.contains(chatId)) return;
    peer.subAgentFollows.add((chatId, agentId));
    final records = await repo.subAgentRecords(chatId, agentId);
    await peer.send(
      SyncMessage.subAgentAppend(
        chatId: chatId,
        agentId: agentId,
        from: fromLine,
        records: fromLine < records.length
            ? records.sublist(fromLine)
            : const [],
      ),
    );
  }

  void _serveClose(LivePeer peer, SyncSubAgentClose close) =>
      peer.subAgentFollows.remove((close.chatId, close.agentId));

  /// A running sub-agent's appends, to the peers following its transcript.
  void heard(SubAgentAppend append) {
    final message = SyncMessage.subAgentAppend(
      chatId: append.chatId,
      agentId: append.agentId,
      from: append.from,
      records: append.records,
    );
    for (final peer in _host.peers.live) {
      if (peer.subAgentFollows.contains((append.chatId, append.agentId))) {
        unawaited(peer.send(message));
      }
    }
  }

  Future<void> dispose() async {
    _follows.clear();
    await _updates.close();
  }
}
