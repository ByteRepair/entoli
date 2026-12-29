import "dart:async";

import "package:collection/collection.dart" show ListExtensions;
import "package:entoli_core/model/chat_log.dart" show ChatRecord, PartRecord;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show ArtifactPart, ChatState, ChatStateWithoutDraft;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart" show ChatFiles;

import "artifact_bytes.dart";
import "chat_resources.dart";
import "follows.dart";
import "paired_chats.dart";
import "peers.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// The replicator of the chat-log namespace (`DataNamespaces.chatLog`): a chat
/// followed from another device, both ends — the mirror asking for the log
/// from where it got to and taking what follows, and the home device
/// answering and sending on everything written after.
///
/// The log's wire is its own, which is why it is a namespace that is not a
/// settings document.
class ChatMirroring implements SyncFeature {
  ChatMirroring(this._host, this._chats);

  final SyncHost _host;
  final PairedChats _chats;

  /// A mirrored chat's artifact was re-published at its home device; the
  /// cached zip is already dropped, so a mounted copy can fetch it fresh.
  final _republished = StreamController<RepublishedArtifact>.broadcast();
  Stream<RepublishedArtifact> get artifactRepublished => _republished.stream;

  /// The chats followed across reconnects; each is asked for again, from
  /// where its mirror is, whenever its device lists it anew.
  late final _follows = Follows<String>(
    (peer, chatId) => unawaited(_open(peer, chatId)),
  );

  /// A long log goes in pieces this long, each one further along for the
  /// mirror to say.
  static const _recordsPerAppend = 64;

  bool follows(String chatId) => _follows.contains(chatId);

  void follow(String chatId) => _follows.follow(chatId, _chats.hostOf(chatId));

  /// No unsubscribe message: the home side drops a subscription when the
  /// mirror vanishes from its welcome round-trip, and an unwatched stream
  /// costs nothing until a turn runs in it.
  void unfollow(String chatId) => _follows.unfollow(chatId);

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case final SyncChatOpen open:
        await _serveOpen(peer, open);
      case final SyncChatSnapshot snapshot:
        _onSnapshot(peer, snapshot);
      case final SyncRecordAppend append:
        _onAppend(peer, append);
      case final SyncStateDiff diff:
        _onStateDiff(peer, diff);
      case final SyncCardStatesPatch patch:
        _onCardStatesPatch(peer, patch);
      case final SyncChatMoved moved:
        _onMoved(peer, moved);
      case final SyncChatDeleted deleted:
        _onDeleted(peer, deleted);
      case final SyncCopyIndex index:
        _onCopyIndex(peer, index);
      default:
        throw ArgumentError.value(message, "message", "not a mirror's");
    }
  }

  // ---------------------------------------------------------- the mirror

  /// [peer] listed its chats. Mirrors of it not in [chats] go; those in it
  /// are added or refreshed, keeping records already held so the opens
  /// resume rather than restart. On a [reconnect] every chat followed is
  /// asked for again, otherwise only those just added: one open already
  /// would have a turn's appends arrive twice. Answers the chats asked for.
  Set<String> onListed(
    LivePeer peer,
    List<ChatState> chats, {
    required List<String> omadaProjects,
    required bool reconnect,
  }) {
    final added = _chats.listed(peer, chats, omadaProjects: omadaProjects);
    final listed = {for (final chat in chats) chat.id};
    final opens = reconnect ? listed : added;
    _follows.reopen(peer, opens.contains);
    if (reconnect) {
      _chats.offline.connected(peer.deviceId, listed);
    } else {
      for (final chatId in added) {
        _chats.offline.refresh(peer.deviceId, chatId);
      }
    }
    return {
      for (final chatId in opens)
        if (follows(chatId)) chatId,
    };
  }

  /// Follow [chatId] on [peer] from what is held of it: where that is
  /// nothing, from what a copy kept here shares with it.
  Future<void> _open(LivePeer peer, String chatId) async {
    final mirror = _chats[chatId];
    if (mirror == null) return;
    mirror.opening();
    _chats.touch(chatId);
    if (mirror.records.isEmpty) {
      mirror.seed(await _chats.offline.sharedLog(chatId));
      // Gone while the copy was read, and the load with it.
      if (peer.isClosed) return;
    }
    final (:fromLine, :sharedHash) = mirror.resumeAt;
    await peer.send(
      SyncMessage.chatOpen(
        chatId: chatId,
        fromLine: fromLine,
        sharedHash: sharedHash,
      ),
    );
  }

  /// Records already held are kept up to where the home device says its own
  /// follow from: a resume asks from the line this mirror got to, so what
  /// follows is the tail.
  void _onSnapshot(LivePeer peer, SyncChatSnapshot snapshot) {
    final mirror = _chats.change(
      peer.deviceId,
      snapshot.chatId,
      (mirror) => mirror
        ..state = mirror.stateAfterOpen(snapshot.state)
        ..cardStates = snapshot.cardStates
        ..answered(
          fromLine: snapshot.fromLine,
          totalLines: snapshot.totalLines,
        ),
    );
    if (mirror == null) return;
    // A zip missing from the cache either never came or its refresh failed
    // before a disconnect; re-announcing it lets a mounted copy retry.
    final missing = {
      for (final artifactId in _artifactsIn(mirror.records))
        if (!_chats.byteCache.has(
          snapshot.chatId,
          ChatResources.artifactName(artifactId),
        ))
          artifactId,
    };
    _announceArtifacts(snapshot.chatId, missing);
  }

  void _onAppend(LivePeer peer, SyncRecordAppend append) {
    final chatId = append.chatId;
    final mirror = _chats.change(
      peer.deviceId,
      chatId,
      (m) => m.appended(append.records),
    );
    if (mirror == null) return;
    // A re-publish names its artifact again; a zip fetched before that is
    // stale, and this is where a mirror can tell. One event per artifact.
    final republished = _artifactsIn(append.records);
    for (final artifactId in republished) {
      _chats.byteCache.dropResource(
        chatId,
        ChatResources.artifactName(artifactId),
      );
    }
    _announceArtifacts(chatId, republished);
  }

  static Set<String> _artifactsIn(Iterable<ChatRecord> records) => {
    for (final record in records)
      if (record case PartRecord(part: ArtifactPart(:final artifactId)))
        artifactId,
  };

  void _announceArtifacts(String chatId, Set<String> artifactIds) {
    for (final artifactId in artifactIds) {
      if (!_republished.isClosed) {
        _republished.add((chatId: chatId, artifactId: artifactId));
      }
    }
  }

  void _onStateDiff(LivePeer peer, SyncStateDiff diff) =>
      _chats.change(peer.deviceId, diff.chatId, (m) => m.state = diff.state);

  void _onCardStatesPatch(LivePeer peer, SyncCardStatesPatch patch) => _chats
      .change(peer.deviceId, patch.chatId, (m) => m.cardStates = patch.states);

  void _onMoved(LivePeer peer, SyncChatMoved moved) {
    final was = _chats[moved.chatId]?.state.project;
    _chats.change(
      peer.deviceId,
      moved.chatId,
      (m) => m.state = m.state.copyWith(project: moved.project),
    );
    // The settings document is filed under the chat's project.
    if (was != moved.project) {
      unawaited(_chats.forgetSettings(peer.deviceId, moved.chatId, was));
    }
  }

  void _onDeleted(LivePeer peer, SyncChatDeleted deleted) =>
      _chats.drop(peer.deviceId, deleted.chatId);

  /// A kept chat's index carries its head, which a mirror takes too.
  void _onCopyIndex(LivePeer peer, SyncCopyIndex index) {
    if (index case SyncCopyIndex(:final state?)) {
      _chats.change(peer.deviceId, state.id, (mirror) => mirror.state = state);
    }
  }

  /// [deviceId] went: its mirrors stay as stale snapshots, and the chats this
  /// device served it are said to have stopped moving too.
  void peerGone(String deviceId, LivePeer? live) {
    for (final chatId in {...?live?.subscriptions, ..._chats.of(deviceId)}) {
      _chats[chatId]?.stopped();
      _chats.touch(chatId);
    }
  }

  // ------------------------------------------------------- the home device

  /// A peer wants to follow one of this device's chats. Unknown ids get an
  /// explicit deletion rather than silence: a mirror that opened a chat
  /// deleted moments ago must hear that it is gone.
  Future<void> _serveOpen(LivePeer peer, SyncChatOpen open) async {
    // Until there are chats here, nothing is listed to open; one asked for
    // regardless is opened again once [SyncHub.attach] lists them.
    final repo = _host.repo;
    if (repo == null) return;
    final chatId = open.chatId;
    // Before the reads: what a turn appends meanwhile reaches the mirror
    // twice, ahead of the snapshot and in it, and the snapshot's `fromLine`
    // drops the first. After them, it would reach it not at all.
    peer.subscriptions.add(chatId);
    // The state rather than `openChat`, which replays the whole log to build
    // a `Chat` this would throw away.
    final (state, records, cardStates) = await (
      repo.loadState(chatId),
      repo.readRecords(chatId),
      repo.cards.of(chatId),
    ).wait;
    if (state == null) {
      logFailure("sync", "asked for chat $chatId, which is not here");
      peer.subscriptions.remove(chatId);
      await peer.send(SyncMessage.chatDeleted(chatId: chatId));
      _host.peers.refreshServed();
      return;
    }
    final from = _resumeFrom(records, open.fromLine, open.sharedHash);
    // The chat's settings go before its head, so the mirror holds them by the
    // time it reads the chat.
    await _publishWindows(chatId);
    await _shareMeta(peer, chatId, state.project);
    // Queued in one go, so that nothing a turn appends meanwhile lands
    // between them; in pieces, so that the far end can say how far it is.
    await Future.wait([
      peer.send(
        SyncMessage.chatSnapshot(
          chatId: chatId,
          state: state.withoutDraft,
          cardStates: cardStates,
          fromLine: from,
          totalLines: records.length,
        ),
      ),
      for (final page in records.sublist(from).slices(_recordsPerAppend))
        _sendRecords(peer, chatId, page),
    ]);
    _host.peers.refreshServed();
  }

  /// What was written to one of this device's chats, to whichever peers
  /// follow it. A deletion reaches every peer: one holding a mirror of
  /// something gone must be told even if it never opened the records.
  void heard(RepoEvent event) {
    final peers = _host.peers;
    switch (event) {
      case Appended(:final chatId, :final records):
        for (final peer in peers.live) {
          if (peer.subscriptions.contains(chatId)) {
            unawaited(_sendRecords(peer, chatId, records));
          }
        }
      case StateChanged(:final state):
        peers.toSubscribers(
          state.id,
          SyncMessage.stateDiff(chatId: state.id, state: state.withoutDraft),
        );
      case MetaChanged(:final chatId):
        unawaited(_shareMetaWithSubscribers(chatId));
      case CardStatesChanged(:final chatId, :final states):
        peers.toSubscribers(
          chatId,
          SyncMessage.cardStatesPatch(chatId: chatId, states: states),
        );
      case Moved(:final chatId, :final project):
        peers.toSubscribers(
          chatId,
          SyncMessage.chatMoved(chatId: chatId, project: project),
        );
        // The chat's settings document is filed under its project: a mirror
        // reads them at the new one from now on.
        unawaited(_shareMetaWithSubscribers(chatId));
      case Deleted(:final chatId):
        for (final peer in peers.live) {
          peer.subscriptions.remove(chatId);
          unawaited(peer.send(SyncMessage.chatDeleted(chatId: chatId)));
        }
        peers.refreshServed();
      case ProjectSettingsChanged() || ProjectsChanged():
        break;
    }
  }

  /// [peer] is told the settings document of [chatId] in [project].
  Future<void> _shareMeta(LivePeer peer, String chatId, String? project) =>
      _host.shareSettings?.call(
        peer.deviceId,
        SettingAddress.chat(SettingsOrigin.here, chatId, project: project),
      ) ??
      Future.value();

  /// The model windows the chat is measured against are this device's to
  /// resolve, and travel in its settings document for a mirror to show them.
  /// A write that did not land is the file's failure, not the chat's: the
  /// settings still go, with the windows the document last held.
  Future<void> _publishWindows(String chatId) async {
    try {
      await _host.repo?.publishContextWindows(chatId);
    } catch (e) {
      logFailure("sync", "$chatId's model windows were not kept", e);
    }
  }

  /// Every peer following [chatId] is told its settings document.
  Future<void> _shareMetaWithSubscribers(String chatId) async {
    final state = await _host.repo?.loadState(chatId);
    if (state == null) return;
    await _publishWindows(chatId);
    // One peer's sharing awaits; a peer connecting or dropping meanwhile
    // must not move the list under it.
    for (final peer in [..._host.peers.live]) {
      if (peer.subscriptions.contains(chatId)) {
        await _shareMeta(peer, chatId, state.project);
      }
    }
  }

  Future<void> _sendRecords(
    LivePeer peer,
    String chatId,
    List<ChatRecord> records,
  ) async {
    if (records.isEmpty) return;
    await peer.send(SyncMessage.recordAppend(chatId: chatId, records: records));
  }

  /// The line a mirror holding [fromLine] of [records] is sent the rest
  /// from: there where [sharedHash] proves them, the start where it does not.
  /// A build before the hash proves nothing and splices onto what it holds,
  /// so it is answered as it always was.
  static int _resumeFrom(
    List<ChatRecord> records,
    int fromLine,
    String? sharedHash,
  ) => switch (sharedHash) {
    null => fromLine.clamp(0, records.length),
    _ when ChatFiles.logBegins(records, fromLine, sharedHash) => fromLine,
    _ => 0,
  };

  Future<void> dispose() async {
    _follows.clear();
    await _republished.close();
  }
}
