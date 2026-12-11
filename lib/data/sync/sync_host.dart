import "dart:async";

import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/sync/protocol.dart";

import "peer_requests.dart";
import "peers.dart";
import "remote_turns.dart";

/// What every feature of a hub reaches: the connected peers, the requests
/// out to them, and this device's chats and turns once the container has
/// handed them over.
class SyncHost {
  SyncHost(this.peers);

  final SyncPeers peers;
  final requests = PeerRequests();
  late final listing = ChatListing(this);

  /// This device's chats: null until attached, and every serving feature is
  /// inert until then.
  ChatRepository? repo;

  /// How this device runs a turn a peer drives: null until the container has
  /// one, which is every test that is only about the wire.
  RemoteTurns? turns;

  Future<bool> isProject(String? project) async =>
      await repo?.isProject(project) ?? false;
}

/// This device's chats and projects, as its peers are told them: whole on
/// connecting, and again whenever a chat or a project appears or goes.
class ChatListing {
  ChatListing(this._host);

  final SyncHost _host;

  /// Which chats the peers were last told of. Only so a chat appearing can be
  /// noticed: reading the list off disk on every `saveState` of every turn
  /// would not be cheap.
  var _told = <String>{};

  /// A chat nobody was told of is a new one, at its first save, and goes out
  /// now rather than at the next reconnect.
  void heard(RepoEvent event) {
    switch (event) {
      case StateChanged(:final state) when !_told.contains(state.id):
      case ProjectsChanged():
        unawaited(announce());
      case Deleted(:final chatId):
        _told.remove(chatId);
      default:
        break;
    }
  }

  /// What [peer] is told on connecting; null where nothing is served.
  Future<List<ChatState>?> welcome(LivePeer peer) async {
    final repo = _host.repo;
    if (repo == null) return null;
    final chats = await _list(repo);
    await peer.send(
      SyncMessage.welcome(
        chats: chats,
        omadaProjects: repo.omadaProjects(chats),
        projects: await repo.listProjects(),
      ),
    );
    return chats;
  }

  /// Every peer, told again.
  Future<void> announce() async {
    final repo = _host.repo;
    if (repo == null || _host.peers.isEmpty) return;
    final chats = await _list(repo);
    final message = SyncMessage.chatsChanged(
      chats: chats,
      omadaProjects: repo.omadaProjects(chats),
      projects: await repo.listProjects(),
    );
    for (final peer in _host.peers.live) {
      unawaited(peer.send(message));
    }
  }

  Future<List<ChatState>> _list(ChatRepository repo) async {
    final chats = await repo.listChats();
    _told = {for (final chat in chats) chat.id};
    return chats;
  }
}
