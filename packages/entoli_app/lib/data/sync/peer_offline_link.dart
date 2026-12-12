import "dart:async";
import "dart:typed_data";

import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "chat_resources.dart";
import "copy_transfers.dart";
import "offline_link.dart";
import "paired_chats.dart";
import "resource_transfers.dart";
import "sync_host.dart";

/// The offline copies' way to the peers, and to this device's turns.
class PeerOfflineLink implements OfflineLink {
  const PeerOfflineLink(this._host, this._chats, this._transfers);

  final SyncHost _host;
  final PairedChats _chats;
  final ResourceTransfers _transfers;

  @override
  Iterable<String> get online => [
    for (final peer in _host.peers.live)
      if (!peer.isClosed) peer.deviceId,
  ];

  @override
  CopyTransfers get transfers => _chats.transfers;

  @override
  Future<void> send(String peerId, SyncMessage message) async =>
      _host.peers[peerId]?.send(message);

  @override
  Future<SyncCopyIndex?> ask(
    String peerId,
    SyncMessage Function(String requestId) request,
  ) => _host.requests.ask(
    _host.peers[peerId],
    "a chat kept of $peerId",
    request,
    (m) => m is SyncCopyIndex ? m.requestId : null,
    timeout: null,
  );

  @override
  Future<Uint8List?> fetch(String peerId, String chatId, String path) =>
      _transfers.fetch(
        _host.peers[peerId],
        chatId,
        ChatResources.copyName(path),
        onProgress: (received) => transfers.crossed(chatId, path, received),
      );

  @override
  bool isHome(String peerId, String chatId) => _chats.isOf(peerId, chatId);

  @override
  bool isBusy(String chatId) => _host.turns?.isBusy(chatId) ?? false;

  @override
  Future<void> idle(String chatId) async => _host.turns?.idle(chatId);

  @override
  void reload(String chatId) => unawaited(_host.turns?.reload(chatId));

  @override
  Future<void> writeProject(String? project, ProjectSettings settings) async =>
      _host.turns?.writeProject(project, settings);

  @override
  void copiesChanged() => _chats.copiesChanged();
}
