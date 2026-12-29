import "dart:async";

import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show ChatState, ChatStateWithoutDraft;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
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

  /// Tells a peer what this device holds of the settings document [at] names,
  /// where the pair syncs. Bound by the hub; null in a test that is only
  /// about the wire.
  Future<void> Function(String peerId, SettingAddress at)? shareSettings;

  /// [peer] is told the settings document of [chatId] in [project].
  Future<void> shareChatMeta(LivePeer peer, String chatId, String? project) =>
      shareSettings?.call(
        peer.deviceId,
        SettingAddress.chat(SettingsOrigin.here, chatId, project: project),
      ) ??
      Future.value();

  /// The model windows [chatId] is measured against are this device's to
  /// resolve, and travel in its settings document for a mirror to show them.
  /// A write that did not land is the file's failure, not the chat's: the
  /// settings still go, with the windows the document last held.
  Future<void> publishWindows(String chatId) async {
    try {
      await repo?.publishContextWindows(chatId);
    } catch (e) {
      logFailure("sync", "$chatId's model windows were not kept", e);
    }
  }

  Future<bool> isProject(String? project) async =>
      await repo?.isProject(project) ?? false;
}

/// This device's chats and projects, as its peers are told them: whole on
/// connecting, and again whenever a chat or a project appears or goes.
class ChatListing {
  ChatListing(this._host);

  final SyncHost _host;

  /// Which chats the peers were last told of; only so a chat appearing can be
  /// noticed, as reading the list on every `saveState` would not be cheap.
  var _told = <String>{};

  /// The listing last read and sent; the next is read only once it has gone,
  /// or two read at once could go out oldest last.
  Future<void> _last = Future.value();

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
    return _inTurn(() async {
      final chats = await _list(repo);
      final projects = await repo.listProjects();
      // Queued, which keeps its place among the listings, rather than sent:
      // a slow link would hold every other peer's next listing behind it.
      unawaited(
        peer.send(
          SyncMessage.welcome(
            chats: chats,
            omadaProjects: repo.omadaProjects(chats),
            projects: projects,
          ),
        ),
      );
      return chats;
    });
  }

  Future<void> announce() async {
    final repo = _host.repo;
    if (repo == null || _host.peers.isEmpty) return;
    await _inTurn(() async {
      final chats = await _list(repo);
      final message = SyncMessage.chatsChanged(
        chats: chats,
        omadaProjects: repo.omadaProjects(chats),
        projects: await repo.listProjects(),
      );
      for (final peer in _host.peers.live) {
        unawaited(peer.send(message));
      }
    });
  }

  Future<T> _inTurn<T>(Future<T> Function() send) {
    final turn = _last.then((_) => send());
    _last = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  Future<List<ChatState>> _list(ChatRepository repo) async {
    final chats = await repo.listChats();
    _told = {for (final chat in chats) chat.id};
    // A composer draft stays on the device it was typed on.
    return [for (final chat in chats) chat.withoutDraft];
  }
}
