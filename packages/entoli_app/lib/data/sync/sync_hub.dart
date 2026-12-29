import "dart:async";

import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;

import "package:entoli_core/agent/memory/store.dart" show Memories;
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_log.dart" show ChatRecord;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show Attachment, Chat, ChatState, ToolApproval;
import "package:entoli_core/model/offline_project.dart" show isOfflineProject;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart" show SettingScope;
import "package:entoli_core/model/sub_agent_log.dart" show SubAgentAppend;
import "package:entoli_core/model/sub_agents.dart" show RunningSubAgent;
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/data_merge.dart" show WireFields;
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
import "crypto.dart";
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
import "sync_feature.dart";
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
/// watches elsewhere.
class SyncHub implements ArtifactBytes, RemoteWriter {
  SyncHub({
    required this.identity,
    required this.crypto,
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
      projectOf: (chatId) async =>
          switch (await _host.repo?.loadState(chatId)) {
            final state? => (project: state.project),
            null => null,
          },
      owns: (at) async {
        if (at.scope == SettingScope.project) {
          return _host.isProject(at.project);
        }
        final chatId = at.chat;
        if (chatId == null) return false;
        final state = await _host.repo?.loadState(chatId);
        return state != null && !isOfflineProject(state.project);
      },
      written: _documentWritten,
    );
    _host.shareSettings = settingsSync.offer;
    _signaling = SyncPairing(
      identity: identity,
      crypto: crypto,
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

  /// This device's libsodium state; sync's cryptography all comes from it.
  final SyncCrypto crypto;

  final DeviceRegistry registry;

  /// The user's own devices meeting through iCloud, where this build can.
  CloudSync? get cloud => _signaling.cloud;

  late final SettingsSync settingsSync;

  /// The store the settings documents live in: bound by the container once
  /// the app data exists, and shared with the hub's features.
  set data(AppData? data) => settingsSync.data = data;

  late final SyncPeers _peers = SyncPeers(registry);

  late final SyncPairing _signaling;

  /// Every paired device with how it stands; the UI's whole view of sync.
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
  Future<void> pairWith(String text) => _signaling.pairWith(text);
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
  late final _chats = PairedChats(_peers, () => settingsSync.data);

  final _transfers = ResourceTransfers();

  /// A chat's log does not travel as a document: mirroring replicates it on
  /// its own wire.
  late final _mirroring = ChatMirroring(_host, _chats);

  late final _writes = ChatWrites(_host, _chats, () => settingsSync.data);
  late final _turns = DrivenTurns(_host, _chats);
  late final _subAgents = SubAgentTranscripts(_host, _chats);
  late final _projects = PairedProjects(
    _host,
    () => _chats.offline,
    () => settingsSync.data,
  );
  late final _memories = ProjectMemories(_host);
  late final _resources = ChatResources(_host, _chats, _transfers);
  late final _workspaces = SharedWorkspaces(
    _transfers,
    hostOf: _chats.hostOf,
    repo: () => _host.repo,
  );

  /// Every namespace that crosses on a wire of its own, by the replicator that
  /// names it: a chat's log's is the mirroring ([ChatMirroring.namespace]).
  late final _replicators = NamespaceReplicators([_mirroring]);

  OfflineChats get _offline => _chats.offline;

  StreamSubscription<RepoEvent>? _changesSub;
  StreamSubscription<SubAgentAppend>? _subAgentSub;

  /// Whether the hub has been given the repository the serving side is built
  /// on; false is a device that pairs, and then serves nothing at all.
  @visibleForTesting
  bool get isServing => _host.repo != null;

  /// The replicator bound to [namespace], which is what the hub routes that
  /// namespace's arms to.
  @visibleForTesting
  NamespaceReplicator replicatorOf(DataNamespace namespace) =>
      _replicators.of(namespace);

  /// The repository arrives after construction, and serving-side everything is
  /// inert until this is called; with [offline], chats are kept for when their
  /// device is away.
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
    // A peer that came first was greeted with no chats to list, and an open
    // it sent went unanswered; listing them now has it open them again.
    for (final peer in _peers.live) {
      unawaited(_welcome(peer));
    }
  }

  /// Set by the container once there is a way to run a turn; null until then,
  /// which is every test that is only about the wire.
  RemoteTurns? get remoteTurns => _host.turns;
  set remoteTurns(RemoteTurns? turns) => _host.turns = turns;

  // -------------------------------------------------------------- the router

  /// Every arm of [SyncMessage] lands here, in arrival order per peer;
  /// whatever it was, a request waiting on it hears it after.
  Future<void> _dispatch(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case SyncPing():
        await peer.send(const SyncMessage.pong());
      case SyncPong():
        break; // its frame was counted on arrival, in [SecureChannel.lastFrame]
      case SyncDisconnect():
        await peer.close();
        _peers.setStatus(peer.deviceId, PeerStatus.disconnected);
      case SyncReply():
        break; // an answer, for [PeerRequests.heard] below
      case final SyncResourceChunk chunk:
        _transfers.received(peer, chunk);
      case final SyncDataOffer offer:
        await settingsSync.received(peer.deviceId, offer);
      case final SyncDataWrite write:
        await settingsSync.receivedWrite(peer.deviceId, write);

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
      default:
        await _featureFor(message).handle(peer, message);
    }
    _host.requests.heard(peer, message);
  }

  /// The feature each arm is about. Exhaustive, so a new arm does not
  /// compile until it is given to one. A namespace replicated on a wire of
  /// its own is routed to whichever feature the table binds to that namespace.
  SyncFeature _featureFor(SyncMessage message) => switch (message) {
    SyncChatOpen() ||
    SyncChatSnapshot() ||
    SyncRecordAppend() ||
    SyncStateDiff() ||
    SyncCardStatesPatch() ||
    SyncChatMoved() ||
    SyncChatDeleted() ||
    SyncCopyIndex() => _replicators.of(DataNamespaces.chatLog),
    SyncStateWrite() || SyncRetitle() || SyncChatDelete() => _writes,
    SyncPromptSend() ||
    SyncChatStart() ||
    SyncTurnResume() ||
    SyncTurnAbort() ||
    SyncCallStop() ||
    SyncCallBackground() ||
    SyncSteerNow() ||
    SyncApprovalRespond() ||
    SyncQuestionsRespond() ||
    SyncEditResend() ||
    SyncRegenerate() ||
    SyncReact() ||
    SyncCardState() ||
    SyncThreadStep() ||
    SyncThreadDelete() ||
    SyncMcpSetup() ||
    SyncTurnState() => _turns,
    SyncSubAgentOpen() ||
    SyncSubAgentClose() ||
    SyncSubAgentAppend() => _subAgents,
    SyncProjectOpen() ||
    SyncProjectClose() ||
    SyncProjectCreate() ||
    SyncProjectDelete() ||
    SyncProjectSnapshot() ||
    SyncProjectPrompts() => _projects,
    SyncMemoryCall() => _memories,
    SyncResourceRequest(:final resource)
        when resource.startsWith(SharedWorkspaces.resourcePrefix) =>
      _workspaces,
    SyncWorkspaceCall() || SyncWorkspaceAnswer() => _workspaces,
    SyncResourceRequest() => _resources,
    SyncCopyRequest() || SyncCopyStale() => _offline,
    // The connection's own, answered in [_dispatch].
    SyncPing() ||
    SyncPong() ||
    SyncDisconnect() ||
    SyncReply() ||
    SyncResourceChunk() ||
    SyncDataOffer() ||
    SyncDataWrite() ||
    SyncWelcome() ||
    SyncChatsChanged() => throw StateError(
      "${message.runtimeType} is the connection's",
    ),
  };

  /// Sends [fields] as one write to the device [at] names, waiting for the
  /// owner to apply the whole group or say why it will not.
  @override
  Future<String?> writeRemote(SettingAddress at, WireFields fields) async {
    final device = at.origin.deviceId;
    if (device == null) return "not a paired device";
    final peer = _peers[device];
    if (peer == null) return "the device is not connected";
    final reply = await _host.requests.reply(
      peer,
      "writing ${fields.keys.join(", ")} to $device",
      (id) => SyncMessage.dataWrite(
        requestId: id,
        namespace: DataNamespaces.of(at.scope).name,
        project: at.project,
        chat: at.chat,
        origin: device,
        fields: fields,
      ),
    );
    if (reply == null) return "no answer from $device";
    return reply.ok ? null : (reply.reason ?? "refused");
  }

  void _onRepoEvent(RepoEvent event) {
    if (_offline.heard(event)) return;
    _mirroring.heard(event);
    _host.listing.heard(event);
  }

  /// A peer finished the handshake: what this device serves goes out first.
  Future<void> _greet(LivePeer peer) async {
    settingsSync.data?.connect(peer.deviceId);
    unawaited(settingsSync.greet(peer.deviceId));
    await _welcome(peer);
  }

  Future<void> _welcome(LivePeer peer) async {
    final chats = await _host.listing.welcome(peer);
    if (chats != null) {
      unawaited(_offline.tellWhatToKeep(peer.deviceId, chats));
    }
  }

  /// A peer's write to one of this device's documents landed: the change is
  /// reported to whatever follows the repository and told to the devices the
  /// document is shared with.
  Future<void> _documentWritten(
    String peerId,
    SettingAddress at,
    Set<String> keys,
  ) async {
    final repo = _host.repo;
    final ttl = keys.contains(SettingKeys.tempChatTtl.key);
    switch (at.scope) {
      case SettingScope.app:
        // Every peer is told by [SettingsSync.changed], which the watch on
        // the settings document calls.
        if (ttl) await repo?.reanchorAllTtl();
      case SettingScope.project:
        if (ttl) await repo?.reanchorProjectTtl(at.project);
        await repo?.reportProjectSettings(at.project);
        await _shareDocument(
          peerId,
          at,
          (peer) => peer.projectSubscriptions.contains(at.project),
        );
      case SettingScope.chat:
        final chatId = at.chat;
        if (chatId == null) return;
        await repo?.reportMeta(chatId);
        if (ttl) await repo?.reanchorTtl(chatId);
        await _shareDocument(
          peerId,
          at,
          (peer) => peer.subscriptions.contains(chatId),
        );
    }
  }

  /// Tells [writer] and every live peer [subscribed] to the document [at]
  /// names what it now holds: [writer] before the reply that answers its
  /// write, so what it reads next is the settings it just changed.
  Future<void> _shareDocument(
    String writer,
    SettingAddress at,
    bool Function(LivePeer peer) subscribed,
  ) {
    // Queued for each other peer rather than waited on: a peer's offer must
    // not hold this turn, which two peers writing at once would each wait on
    // the other's.
    for (final peer in [..._peers.live]) {
      if (peer.deviceId != writer && subscribed(peer)) {
        unawaited(settingsSync.offer(peer.deviceId, at));
      }
    }
    return settingsSync.shareNow(writer, at);
  }

  /// A live connection ended; its mirrors stay as stale snapshots, which a
  /// reconnect replaces with fresh data.
  void _peerGone(String deviceId) {
    settingsSync.gone(deviceId);
    settingsSync.data?.disconnect(deviceId);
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
  Stream<RepublishedArtifact> get artifactRepublished =>
      _mirroring.artifactRepublished;
  SyncByteCache get byteCache => _chats.byteCache;
  ValueNotifier<Set<String>> get servedChats => _peers.servedChats;

  /// A mirror's head and conversation, as the repository reads them: null
  /// where the chat is not a mirror in use.
  ChatState? stateOf(String chatId) => _writes.stateOf(chatId);
  Chat? chatOf(String chatId) => _writes.chatOf(chatId);

  /// Whether the connection to [chatId]'s home device is up; false for a stale
  /// snapshot.
  bool isChatOnline(String chatId) => _chats.hostOf(chatId) != null;

  void followChat(String chatId) => _mirroring.follow(chatId);
  void unfollowChat(String chatId) => _mirroring.unfollow(chatId);

  /// The chats kept here, listed though no device is connected yet.
  Future<void> loadCopies() async {
    // For their devices' names.
    await _peers.refresh();
    await _offline.load();
  }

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
    ChatMeta? meta,
    List<Attachment> attachments = const [],
  }) => _turns.startChat(project, text, meta: meta, attachments: attachments);

  /// See [DrivenTurns.setUpMcp].
  Future<bool> setUpMcpRemote(
    String chatId,
    String server, {
    Map<String, String> values = const {},
    String? tokens,
  }) => _turns.setUpMcp(chatId, server, values: values, tokens: tokens);

  Future<void> resumeRemote(String chatId) => _turns.resume(chatId);
  Future<void> abortRemote(String chatId) => _turns.abort(chatId);
  Future<void> stopCallRemote(String chatId, String callId) =>
      _turns.stopCall(chatId, callId);
  Future<void> backgroundCallRemote(String chatId, String callId) =>
      _turns.backgroundCall(chatId, callId);
  Future<void> steerNowRemote(String chatId, String messageId) =>
      _turns.steerNow(chatId, messageId);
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
    List<RunningSubAgent> subAgents = const [],
    List<SyncSteering> steering = const [],
    List<String> calls = const [],
  }) => _turns.publish(
    chatId,
    running: running,
    approvals: approvals,
    asks: asks,
    status: status,
    retry: retry,
    subAgents: subAgents,
    steering: steering,
    calls: calls,
  );

  /// Any message straight to the chat's home device, for a test of what that
  /// device refuses.
  @visibleForTesting
  Future<void> sendForTest(String chatId, SyncMessage message) async =>
      _chats.hostOf(chatId)?.send(message);

  /// Any message straight to the paired device [deviceId], as this device
  /// would send it.
  @visibleForTesting
  Future<void> sendToForTest(String deviceId, SyncMessage message) async =>
      _peers[deviceId]?.send(message);

  // ------------------------------------------------------------ sub-agents

  Stream<({String chatId, String agentId})> get subAgentUpdates =>
      _subAgents.updates;
  List<ChatRecord>? subAgentRecords(String chatId, String agentId) =>
      _subAgents.recordsOf(chatId, agentId);
  void followSubAgent(String chatId, String agentId) =>
      _subAgents.follow(chatId, agentId);
  void unfollowSubAgent(String chatId, String agentId) =>
      _subAgents.unfollow(chatId, agentId);

  // ------------------------------------------------------------ projects

  ValueNotifier<Map<String, List<String>>> get deviceProjects =>
      _projects.names;
  Stream<ProjectRef> get projectUpdates => _projects.updates;
  ValueNotifier<Set<String?>> get servedProjects => _peers.servedProjects;

  bool isDeviceOnline(String deviceId) => _peers.hasLive(deviceId);

  RemoteProject? remoteProject(ProjectRef project) => _projects.of(project);
  void followProject(ProjectRef project) => _projects.follow(project);
  void unfollowProject(ProjectRef project) => _projects.unfollow(project);

  /// Null where the write landed, otherwise why its device refused it.
  Future<String?> writeRemoteProject(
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

  void publishProject(String? project) => _projects.publishSettings(project);

  void publishPrompts(String? project) => _projects.publishPrompts(project);

  Memories memoriesOf(ProjectRef project) => _memories.of(project);

  // ------------------------------------------------------------ files

  Workspace workspaceOf(String chatId) => _workspaces.of(chatId);

  Future<Uint8List?> resourceBytes(String chatId, String resource) =>
      _resources.bytes(chatId, resource);
  Future<Uint8List?> fetchResource(String chatId, String resource) =>
      _resources.fetch(chatId, resource);

  @override
  Future<Uint8List?> artifactBytes(String chatId, String artifactId) =>
      _resources.artifactBytes(chatId, artifactId);

  Future<String?> planText(String chatId) => _resources.planText(chatId);

  // ------------------------------------------------------------ devices

  /// What [deviceId] is filed under here, from now on; a rename is local to
  /// this device's address book, like every name in it.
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
    return device != null && (cloud?.keeps(viaCloud: device.viaCloud) ?? false);
  }

  /// [cloudKeeps] for a device as listed, with no registry read.
  bool keepsListed(PeerState device) =>
      cloud?.keeps(viaCloud: device.viaCloud) ?? false;

  Future<void> _refuseIfCloudKeeps(String deviceId) async {
    if (await cloudKeeps(deviceId)) {
      throw StateError("iCloud Sync keeps this device");
    }
  }

  /// Unpairs: drops the record, its secret, and any live connection; the other
  /// device keeps ours until someone revokes there too.
  Future<void> revoke(String deviceId) async {
    await _refuseIfCloudKeeps(deviceId);
    await _peers.remove(deviceId)?.close();
    await _signaling.forgetDevice(deviceId);
    await settingsSync.forget(deviceId);
    // The replica of its settings is a file like the mirrors: gone with it,
    // and nothing of it left in memory to read.
    if (settingsSync.data case final data?) {
      final replica = data.config.fs.directory(
        p.join(data.config.syncDir, deviceId),
      );
      if (replica.existsSync()) {
        try {
          await replica.delete(recursive: true);
        } catch (e) {
          logFailure("sync", "the settings replica of $deviceId stayed", e);
        }
      }
      data.forget(deviceId);
    }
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
    // A merge that was in flight answers after the channel closed; its write
    // must land before the caller's files can go.
    await settingsSync.settle();
    await _offline.settled();
    await _mirroring.dispose();
    _projects.dispose();
    await _chats.dispose();
    await _subAgents.dispose();
    await _signaling.dispose();
    // Last: nothing the closing above kicked off may land after this returns.
    await settingsSync.data?.settle();
    crypto.dispose();
  }
}
