import "dart:async";

import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;

import "package:entoli_core/agent/memory/store.dart" show Memories;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_log.dart" show ChatRecord;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart"
    show Attachment, Chat, ChatState, ToolApproval;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sub_agent_log.dart" show SubAgentAppend;
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_core/model/sync/lan_signaling.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;

import "artifact_bytes.dart";
import "chat_mirroring.dart";
import "chat_resources.dart";
import "chat_writes.dart";
import "cloud/cloud_sync.dart";
import "copy_transfers.dart";
import "driven_turns.dart";
import "offline_chats.dart";
import "paired_chats.dart";
import "paired_projects.dart";
import "pairing.dart";
import "peer_offline_link.dart";
import "peers.dart";
import "project_memories.dart";
import "remote_turns.dart";
import "resource_transfers.dart";
import "settings_sync.dart";
import "shared_workspaces.dart";
import "sub_agent_transcripts.dart";
import "sync_byte_cache.dart";
import "sync_host.dart";

// The pieces' types are part of what a `SyncHub` hands out.
export "copy_transfers.dart" show CopyProgress, TransferDirection;
export "offline_chats.dart" show OfflineStorage;
export "paired_chats.dart" show MirrorChat, RemoteChatEntry;
export "paired_projects.dart" show RemoteProject;
export "peers.dart" show PeerState, PeerStatus;
export "pairing.dart" show PairingActivity, PairingStage;
export "remote_turns.dart";
export "settings_sync.dart";
export "signaling/pairing_payload.dart"
    show PairingOffer, generatePairingCode, generatePsk;

/// What two Entolis do with a channel once [SyncPairing] has opened one:
/// serve this device's chats to whoever is watching, and mirror the ones it
/// watches elsewhere. Each thing they do is a feature holding both of its
/// ends; this is where they are wired together, where a peer's messages are
/// routed to them, and the one object everything outside sync is handed.
class SyncHub implements ArtifactBytes {
  SyncHub({
    required this.identity,
    required this.registry,
    required AppSettings Function() settings,
    String? Function()? turnPassword,
    required LanSignaling? Function() lanSignaling,
    required PeerLinkFactory createLink,
    String? hostname,
    http.Client? client,
    RelayDial? relayDial,
    CloudBoard? cloudBoard,
    required SettingsLedger settingsLedger,
  }) {
    settingsSync = SettingsSync(
      selfId: identity.id,
      ledger: settingsLedger,
      send: (id, message) async => _peers[id]?.send(message),
      pairedAt: (id) async => (await registry.byId(id))?.addedAt,
    );
    _signaling = SyncPairing(
      identity: identity,
      registry: registry,
      settings: settings,
      turnPassword: turnPassword,
      peers: _peers,
      lanSignaling: lanSignaling,
      createLink: createLink,
      onMessage: _dispatch,
      onPeerGone: _peerGone,
      onReady: _greet,
      cloudBoard: cloudBoard,
      hostname: hostname,
      client: client,
      relayDial: relayDial,
    );
  }

  final SyncIdentity identity;
  final DeviceRegistry registry;

  /// The user's own devices meeting through iCloud, where this build can.
  CloudSync? get cloud => _signaling.cloud;

  /// The profile and providers kept in step with each peer that syncs them.
  late final SettingsSync settingsSync;

  late final SyncPeers _peers = SyncPeers(registry);

  /// Getting two devices talking, and keeping a way back.
  late final SyncPairing _signaling;

  /// Every paired device with how it stands. The UI's whole view of sync.
  ValueNotifier<Map<String, PeerState>> get peers => _peers.states;

  // What the pairing side hands out, forwarded so that it stays the hub a
  // page or a test is given.
  ValueNotifier<PairingActivity?> get pairing => _signaling.activity;
  String get deviceName => _signaling.deviceName;
  String get defaultDeviceName => _signaling.defaultDeviceName;
  Future<PairingActivity> startPairingWindow() =>
      _signaling.startPairingWindow();
  void cancelPairingWindow() => _signaling.cancelPairingWindow();

  /// Ends a pairing in flight — the verb every pairing screen's back and
  /// Done is; [cancelPairingWindow] adds the window's own teardown.
  void cancelPairing() => _signaling.cancelPairing();
  Future<String?> pairWith(String text) => _signaling.pairWith(text);
  Future<String> createManualInvite() => _signaling.createManualInvite();
  void cancelManualInvite() => _signaling.cancelManualInvite();
  void confirmPairing(bool ok) => _signaling.confirmPairing(ok);
  Future<void> connect(String deviceId) => _signaling.connect(deviceId);
  void connectAll() => _signaling.connectAll();
  Future<void> dial(String deviceId) => _signaling.dial(deviceId);
  Future<void> disconnect(String deviceId) => _signaling.disconnect(deviceId);
  Future<void> ensureReady() => _signaling.ensureReady();
  Future<void> relisten() => _signaling.relisten();

  @visibleForTesting
  bool admitsReconnect(String psk) => _signaling.admitsReconnect(psk);

  /// The codes-matched gate's own decision, pinned without racing a real
  /// handshake: with no pairing open to ask on, a fresh pair must fail
  /// rather than arm a confirmation nothing can complete.
  @visibleForTesting
  Future<bool> pairingGateForTest(
    String sas,
    String peerName, {
    required bool isNew,
  }) => _signaling.confirmGateForTest(sas, peerName, isNew: isNew);

  @visibleForTesting
  Future<void> establishForTest({
    required ByteChannel link,
    required bool weOffered,
    required String psk,
    String? knownDeviceId,
  }) => _signaling.establishForTest(
    link: link,
    weOffered: weOffered,
    psk: psk,
    knownDeviceId: knownDeviceId,
  );

  // ------------------------------------------------------------ the features

  late final _host = SyncHost(_peers);

  /// The paired devices' chats here: what every feature about a chat reads.
  late final _chats = PairedChats(_peers);

  final _transfers = ResourceTransfers();

  late final _mirroring = ChatMirroring(_host, _chats);
  late final _writes = ChatWrites(_host, _chats);
  late final _turns = DrivenTurns(_host, _chats);
  late final _subAgents = SubAgentTranscripts(_host, _chats);
  late final _projects = PairedProjects(_host, () => _chats.offline);
  late final _memories = ProjectMemories(_host);
  late final _resources = ChatResources(_host, _chats, _transfers);
  late final _workspaces = SharedWorkspaces(_transfers, hostOf: _chats.hostOf);

  OfflineChats get _offline => _chats.offline;

  StreamSubscription<RepoEvent>? _changesSub;
  StreamSubscription<SubAgentAppend>? _subAgentSub;

  /// Whether the hub has been given the repository the serving side is built
  /// on. False is a device that pairs, and then serves nothing at all — which
  /// is what shipped, because `attach` was called by every test's harness and
  /// by nothing in the app.
  @visibleForTesting
  bool get isServing => _host.repo != null;

  /// The repository arrives after construction — the container that holds it
  /// does not exist yet when [SyncHub] is built. Serving-side everything is
  /// inert until this is called.
  ///
  /// With [offline], chats are kept for when their device is away.
  void attach(ChatRepository repo, {OfflineStorage? offline}) {
    if (_host.repo != null) return;
    _host.repo = repo..remote = _writes;
    if (offline != null) {
      _chats.offline = OfflineChats(
        repo,
        offline,
        PeerOfflineLink(_host, _chats, _transfers),
      );
    }
    _changesSub = repo.changes.listen(_onRepoEvent);
    _subAgentSub = repo.subAgentAppends.listen(_subAgents.heard);
    _peers.watchLiveness();
  }

  /// Set by the container once there is a way to run a turn. Null until then,
  /// which is every test that is only about the wire.
  RemoteTurns? get remoteTurns => _host.turns;
  set remoteTurns(RemoteTurns? turns) => _host.turns = turns;

  // -------------------------------------------------------------- the router

  /// Every arm of [SyncMessage] lands here, in arrival order per peer, and
  /// goes to the feature it is about. An arm awaited holds up what [peer]
  /// sent after it until it is done.
  Future<void> _dispatch(LivePeer peer, SyncMessage message) async {
    switch (message) {
      // The connection.
      case SyncPing():
        await peer.send(const SyncMessage.pong());
      case SyncPong():
        break; // its frame was counted on arrival, in [SecureChannel.lastFrame]
      case SyncDisconnect():
        await peer.close();
        _peers.setStatus(peer.deviceId, PeerStatus.disconnected);
      case SyncReply():
        break; // an answer, which [PeerRequests.heard] hands to its asker
      case SyncSettingsOffer():
        await settingsSync.received(peer.deviceId, message);
      case SyncWelcome(:final chats, :final omadaProjects, :final projects) ||
          SyncChatsChanged(:final chats, :final omadaProjects, :final projects):
        final reconnect = message is SyncWelcome;
        final reopened = _mirroring.onListed(
          peer,
          chats,
          omadaProjects: omadaProjects,
          reconnect: reconnect,
        );
        _subAgents.onChatsReopened(peer, reopened);
        _projects.onListed(peer, projects, reconnect: reconnect);

      // A chat followed.
      case final SyncChatOpen open:
        await _mirroring.serveOpen(peer, open);
      case final SyncChatSnapshot snapshot:
        _mirroring.onSnapshot(peer, snapshot);
      case final SyncRecordAppend append:
        _mirroring.onAppend(peer, append);
      case final SyncStateDiff diff:
        _mirroring.onStateDiff(peer, diff);
      case final SyncMetaPatch patch:
        _mirroring.onMetaPatch(peer, patch);
      case final SyncCardStatesPatch patch:
        _mirroring.onCardStatesPatch(peer, patch);
      case final SyncChatMoved moved:
        _mirroring.onMoved(peer, moved);
      case final SyncChatDeleted deleted:
        _mirroring.onDeleted(peer, deleted);

      // A chat written to from its mirror.
      case final SyncStateWrite write:
        await _writes.serveStateWrite(peer, write);
      case final SyncMetaWrite write:
        await _writes.serveMetaWrite(peer, write);
      case final SyncRetitle retitle:
        await _writes.serveRetitle(peer, retitle);
      case final SyncChatDelete delete:
        await _writes.serveDelete(peer, delete);

      // A turn driven from a mirror.
      case final SyncPromptSend send:
        await _turns.servePrompt(peer, send);
      case final SyncChatStart start:
        await _turns.serveChatStart(peer, start);
      case SyncTurnResume() ||
          SyncTurnAbort() ||
          SyncApprovalRespond() ||
          SyncQuestionsRespond() ||
          SyncEditResend() ||
          SyncRegenerate() ||
          SyncReact() ||
          SyncCardState() ||
          SyncThreadStep() ||
          SyncThreadDelete():
        _turns.serveVerb(peer, message);
      case final SyncTurnState turn:
        _turns.onTurnState(peer, turn);

      // A sub-agent's transcript.
      case final SyncSubAgentOpen open:
        await _subAgents.serveOpen(peer, open);
      case final SyncSubAgentClose close:
        _subAgents.serveClose(peer, close);
      case final SyncSubAgentAppend append:
        _subAgents.onAppend(peer, append);

      // A project followed.
      case final SyncProjectOpen open:
        await _projects.serveOpen(peer, open);
      case final SyncProjectClose close:
        _projects.serveClose(peer, close);
      case final SyncProjectWrite write:
        await _projects.serveWrite(peer, write);
      case final SyncProjectCreate create:
        await _projects.serveCreate(peer, create);
      case final SyncProjectDelete delete:
        await _projects.serveDelete(peer, delete);
      case final SyncProjectSnapshot snapshot:
        _projects.onSnapshot(peer, snapshot);
      case final SyncProjectPrompts prompts:
        _projects.onPrompts(peer, prompts);
      case final SyncMemoryCall call:
        await _memories.serve(peer, call);

      // A chat's bytes and files.
      case SyncResourceRequest(:final id, :final resource)
          when resource.startsWith(SharedWorkspaces.resourcePrefix):
        unawaited(_workspaces.sendText(peer, id, resource));
      case SyncResourceRequest(:final id, :final chatId, :final resource):
        final served = _resources.serve(peer, id, chatId, resource);
        // Nothing waits behind a large file.
        if (ChatResources.isLarge(resource)) {
          unawaited(served);
        } else {
          await served;
        }
      case final SyncResourceChunk chunk:
        _transfers.received(peer, chunk);
      // A file may be large, and nothing waits behind it.
      case final SyncWorkspaceCall call:
        unawaited(_workspaces.serve(peer, call, _host.repo));
      case final SyncWorkspaceAnswer answer:
        _workspaces.answered(peer, answer);

      // A chat kept offline. Neither request is waited for: both take the
      // peer's answers, which are behind them in its queue.
      case final SyncCopyRequest request:
        unawaited(_offline.serve(peer.deviceId, request));
      case SyncCopyStale(:final chatId):
        if (_chats.isOf(peer.deviceId, chatId)) {
          _offline.refresh(peer.deviceId, chatId);
        }
      case final SyncCopyIndex index:
        _mirroring.onCopyIndex(peer, index);
    }
    _host.requests.heard(peer, message);
  }

  /// Everything written through the repository, to the features serving it.
  void _onRepoEvent(RepoEvent event) {
    if (_offline.heard(event)) return;
    _mirroring.heard(event);
    _host.listing.heard(event);
  }

  /// A peer finished the handshake: what this device serves goes out first.
  /// The mirror side answers it with chatOpens for whatever it follows.
  Future<void> _greet(LivePeer peer) async {
    unawaited(settingsSync.greet(peer.deviceId));
    final chats = await _host.listing.welcome(peer);
    if (chats != null) {
      unawaited(_offline.tellWhatToKeep(peer.deviceId, chats));
    }
  }

  /// A live connection ended. The peer goes offline; its mirrors stay as
  /// stale snapshots — the page shows its banner and disables the composer,
  /// and a reconnect replaces the whole lot with fresh data.
  void _peerGone(String deviceId) {
    settingsSync.gone(deviceId);
    _offline.disconnected(deviceId);
    _mirroring.peerGone(deviceId, _peers.remove(deviceId));
    _peers.setStatus(deviceId, PeerStatus.offline);
    _peers.refreshServed();
    _chats.relist();
  }

  // ------------------------------------------------------------ chats

  MirrorChat? mirror(String chatId) => _chats[chatId];
  ValueNotifier<List<RemoteChatEntry>> get remotes => _chats.entries;
  ValueListenable<Map<String, CopyProgress>> get copyProgress =>
      _chats.transfers.progress;
  ValueListenable<Map<String, int>> get mirrorLoads => _chats.loads;
  Stream<String> get mirrorUpdates => _chats.updates;
  SyncByteCache get byteCache => _chats.byteCache;
  ValueNotifier<Set<String>> get servedChats => _peers.servedChats;

  /// A mirror's head and conversation, as the repository reads them: null
  /// where the chat is not a mirror in use.
  ChatState? stateOf(String chatId) => _writes.stateOf(chatId);
  Chat? chatOf(String chatId) => _writes.chatOf(chatId);

  /// Whether the connection to [chatId]'s home device is up. False for a
  /// stale snapshot: the page disables the composer and shows its banner.
  bool isChatOnline(String chatId) => _chats.hostOf(chatId) != null;

  void followChat(String chatId) => _mirroring.follow(chatId);
  void unfollowChat(String chatId) => _mirroring.unfollow(chatId);

  /// The chats kept here, listed though no device is connected yet.
  Future<void> loadCopies() async {
    // For their devices' names.
    await _peers.refresh();
    await _offline.load();
  }

  /// Whether to keep a chat that does not say has changed.
  void keepByDefaultChanged() {
    for (final peer in _peers.live) {
      for (final chatId in _chats.of(peer.deviceId)) {
        _offline.refresh(peer.deviceId, chatId);
      }
    }
  }

  // ------------------------------------------------------------ turns

  Future<SyncReply?> sendRemotePrompt(
    String chatId,
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) => _turns.prompt(chatId, text, attachments: attachments, queue: queue);

  Future<SyncReply?> startRemoteChat(
    ProjectRef project,
    String text, {
    List<Attachment> attachments = const [],
  }) => _turns.startChat(project, text, attachments: attachments);

  Future<void> resumeRemote(String chatId) => _turns.resume(chatId);
  Future<void> abortRemote(String chatId) => _turns.abort(chatId);
  Future<void> respondRemoteApproval(
    String chatId,
    String approvalId,
    bool allow,
  ) => _turns.approve(chatId, approvalId, allow);
  Future<void> answerRemoteQuestions(
    String chatId,
    String requestId,
    List<String?> answers,
  ) => _turns.answer(chatId, requestId, answers);
  Future<void> editRemote(String chatId, String messageId, String text) =>
      _turns.edit(chatId, messageId, text);
  Future<void> regenerateRemote(String chatId, String messageId) =>
      _turns.regenerate(chatId, messageId);
  Future<void> reactRemote(String chatId, String messageId, String emoji) =>
      _turns.react(chatId, messageId, emoji);
  Future<void> cardStateRemote(
    String chatId,
    String callId,
    Map<String, dynamic>? state,
  ) => _turns.setCardState(chatId, callId, state);
  Future<void> stepThreadRemote(String chatId, String messageId, int step) =>
      _turns.stepThread(chatId, messageId, step);
  Future<void> deleteThreadRemote(String chatId, String messageId) =>
      _turns.deleteThread(chatId, messageId);

  /// Home side: called by the container on every change of a turn.
  void publishTurn(
    String chatId, {
    required bool running,
    List<ToolApproval> approvals = const [],
    List<SyncAsk> asks = const [],
    String? status,
    String? retry,
  }) => _turns.publish(
    chatId,
    running: running,
    approvals: approvals,
    asks: asks,
    status: status,
    retry: retry,
  );

  /// Any message straight to the chat's home device, for a test of what that
  /// device refuses.
  @visibleForTesting
  Future<void> sendForTest(String chatId, SyncMessage message) async =>
      _chats.hostOf(chatId)?.send(message);

  // ------------------------------------------------------------ sub-agents

  Stream<({String chatId, String callId})> get subAgentUpdates =>
      _subAgents.updates;
  List<ChatRecord>? subAgentRecords(String chatId, String callId) =>
      _subAgents.recordsOf(chatId, callId);
  void followSubAgent(String chatId, String callId) =>
      _subAgents.follow(chatId, callId);
  void unfollowSubAgent(String chatId, String callId) =>
      _subAgents.unfollow(chatId, callId);

  // ------------------------------------------------------------ projects

  ValueNotifier<Map<String, List<String>>> get deviceProjects =>
      _projects.names;
  Stream<ProjectRef> get projectUpdates => _projects.updates;
  ValueNotifier<Set<String?>> get servedProjects => _peers.servedProjects;

  bool isDeviceOnline(String deviceId) => _peers.hasLive(deviceId);

  RemoteProject? remoteProject(ProjectRef project) => _projects.of(project);
  void followProject(ProjectRef project) => _projects.follow(project);
  void unfollowProject(ProjectRef project) => _projects.unfollow(project);
  Future<bool> writeRemoteProject(
    ProjectRef project,
    ProjectSettings settings,
  ) => _projects.write(project, settings);
  Future<bool> createRemoteProject(
    String deviceId,
    String name, {
    ProjectSettings? settings,
  }) => _projects.create(deviceId, name, settings: settings);
  Future<bool> deleteRemoteProject(String deviceId, String name) =>
      _projects.delete(deviceId, name);

  /// Home side: tell whoever follows [project] what its settings are now.
  void publishProject(String? project) => _projects.publishSettings(project);

  /// Home side: the same for its skills and agents.
  void publishPrompts(String? project) => _projects.publishPrompts(project);

  /// A paired device's [project]'s memories.
  Memories memoriesOf(ProjectRef project) => _memories.of(project);

  // ------------------------------------------------------------ files

  /// A mirrored chat's files.
  Workspace workspaceOf(String chatId) => _workspaces.of(chatId);

  /// An attachment of a mirrored chat, from the cache or over the wire.
  Future<Uint8List?> resourceBytes(String chatId, String resource) =>
      _resources.bytes(chatId, resource);
  Future<Uint8List?> fetchResource(String chatId, String resource) =>
      _resources.fetch(chatId, resource);

  @override
  Future<Uint8List?> artifactBytes(String chatId, String artifactId) =>
      _resources.artifactBytes(chatId, artifactId);

  Future<String?> planText(String chatId) => _resources.planText(chatId);

  // ------------------------------------------------------------ devices

  /// What [deviceId] is filed under here, from now on. A rename is local to
  /// this device's address book, like every name in it: the other device
  /// keeps what it calls this one until renamed there too.
  Future<void> rename(String deviceId, String name) async {
    await _refuseIfCloudKeeps(deviceId);
    await registry.rename(deviceId, name);
    // The row is the book's; the mirrors' Remotes rows derive theirs from
    // that same PeerState at rebuild.
    _peers.renamed(deviceId, name);
    _chats.relist();
  }

  /// Whether iCloud Sync keeps [deviceId], leaving the user neither to
  /// rename nor to unpair it.
  Future<bool> cloudKeeps(String deviceId) async {
    final device = await registry.byId(deviceId);
    return device != null && (cloud?.keeps(device) ?? false);
  }

  Future<void> _refuseIfCloudKeeps(String deviceId) async {
    if (await cloudKeeps(deviceId)) {
      throw StateError("iCloud Sync keeps this device");
    }
  }

  /// Unpairs: drops the record, its secret, and any live connection. The
  /// other device keeps ours until someone revokes there too.
  Future<void> revoke(String deviceId) async {
    await _refuseIfCloudKeeps(deviceId);
    await _peers.remove(deviceId)?.close();
    await _signaling.forgetDevice(deviceId);
    await settingsSync.forget(deviceId);
    await _offline.forget(deviceId);
    // By hand, both of them: a registry read only fills gaps, so the row and
    // the mirrors would stay listed, and online, until a restart.
    for (final chatId in _chats.of(deviceId)) {
      _chats.drop(deviceId, chatId);
    }
    _peers.forget(deviceId);
    _projects.forget(deviceId);
    _chats.relist();
    unawaited(_peers.refresh());
  }

  Future<void> dispose() async {
    // Before the peers go: a handshake parked at the codes-matched gate
    // unwinds only when this completes its confirmation, and its tail would
    // otherwise file a peer into a registry that has already been torn down.
    cancelPairingWindow();
    await _changesSub?.cancel();
    await _subAgentSub?.cancel();
    // Before the mirror state below: closing a peer runs [_peerGone], which
    // reads it.
    await _peers.dispose();
    await _offline.settled();
    _mirroring.dispose();
    _projects.dispose();
    await _chats.dispose();
    await _subAgents.dispose();
    await _signaling.dispose();
  }
}
