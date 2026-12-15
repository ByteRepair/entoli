import "dart:typed_data";

import "package:entoli_core/model/availability.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;
import "package:entoli_core/transcript/storage.dart";
import "package:entoli_core/transcript/turn_driver.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;

import "../../data/sync/remote_workspace.dart";
import "../../data/sync/sync_hub.dart"
    show CopyProgress, RemoteChatEntry, TransferDirection;
import "../../providers.dart";
import "../app_items.dart";
import "../chat_controller.dart";
import "../hosted_chat.dart";
import "../mirror_controller.dart";
import "../sub_agent_records.dart";
import "device.dart";

/// A chat, the same to everything that shows or changes one wherever it lives
/// and runs. [deviceChatProvider] is the one place that tells them apart.
///
/// Which it is changes as a paired device goes and comes back, so one is
/// looked up for each use rather than held across an await.
sealed class DeviceChat {
  DeviceChat(this._ref, this.id);

  final Ref _ref;
  final String id;

  /// Whether this device is its home.
  bool get livesHere;

  /// The paired device its turns run on, its files and its browser there too;
  /// null for this one.
  String? get runsOn;

  bool get runsHere => runsOn == null;

  /// What its home device is called, null where that is this one.
  ProviderListenable<String?> get homeName;

  /// Whether a copy of a paired device's is kept here.
  late final ProviderListenable<bool> kept = _entryProvider(
    id,
  ).select((entry) => entry?.kept ?? false);

  /// How far what it is made of has got, while it crosses: a kept copy's
  /// files.
  ProviderListenable<CopyProgress?> get progress => _copyProgress;

  late final _copyProgress = copyProgressProvider.select((chats) => chats[id]);

  /// What of it can be changed now.
  ProviderListenable<Access> get access;

  ProviderListenable<ChatViewState> get view;

  /// What its turns and edits are driven through: null where it can be read
  /// and not written to.
  ProviderListenable<TurnDriver?> get driver;

  /// It as this device drives it: null where it runs on another.
  HostedChat? get hosted;

  /// Whether [item] can run on it, and why not where it cannot.
  Availability allows(AppItem item) =>
      livesHere ? const Available() : onPairedChat(item);

  /// The directory its commands run in, and their home; null where those are
  /// not on this machine.
  ({String own, String home})? workspace({required String? project});

  /// Its own files, under `root` of `workspace`, wherever they are.
  ({Workspace workspace, String root}) files({required String? project});

  /// Whether what [files] gave can be changed now: not once the chat runs
  /// elsewhere.
  late final ProviderListenable<bool> filesWritable = Provider((ref) {
    final now = ref.watch(deviceChatProvider(id));
    return now.runsOn == runsOn && ref.watch(now.access) == Access.full;
  });

  /// What sub-agent [agentId] wrote: its whole transcript.
  SubAgentRecords subAgent(String agentId);

  /// An attachment's bytes.
  Future<Uint8List?> readResource(String name);

  /// The text of its `PLAN.md`.
  Future<String?> readPlan();
}

/// One that runs here: this device's own, unless a [CopiedChat].
class LocalChat extends DeviceChat {
  LocalChat(super.ref, super.id);

  @override
  bool get livesHere => true;

  @override
  String? get runsOn => null;

  @override
  late final ProviderListenable<String?> homeName = constant(null);

  @override
  late final access = constant(Access.full);

  @override
  ProviderListenable<ChatViewState> get view => chatControllerProvider(id);

  @override
  ProviderListenable<TurnDriver> get driver => hostedChatOf(id);

  @override
  HostedChat get hosted => _ref.read(hostedChatOf(id));

  @override
  ({String own, String home}) workspace({required String? project}) {
    final config = _ref.read(appConfigProvider);
    return (
      own: config.workspaceDir(id, project: project),
      home: config.projectWorkspaceDir(project: project),
    );
  }

  @override
  ({Workspace workspace, String root}) files({required String? project}) => (
    workspace: _ref.read(workspaceProvider),
    root: workspace(project: project).own,
  );

  @override
  SubAgentRecords subAgent(String agentId) =>
      LocalSubAgentRecords(_ref.read(chatRepositoryProvider), id, agentId);

  @override
  Future<Uint8List?> readResource(String name) =>
      _ref.read(chatRepositoryProvider).readResource(id, name);

  @override
  Future<String?> readPlan() => _ref.read(chatRepositoryProvider).readPlan(id);
}

/// A paired device's, carried on here in its copy while that is away.
class CopiedChat extends LocalChat {
  CopiedChat(super.ref, super.id);

  @override
  bool get livesHere => false;

  @override
  ProviderListenable<String?> get homeName => _homeNameOf(id);
}

/// A paired device's, read from there and run there.
class MirroredChat extends DeviceChat {
  MirroredChat(super.ref, super.id, this.deviceId);

  final String deviceId;

  @override
  bool get livesHere => false;

  @override
  String get runsOn => deviceId;

  @override
  ProviderListenable<String?> get homeName => _homeNameOf(id);

  @override
  ProviderListenable<Access> get access => _entryProvider(
    id,
  ).select((entry) => entry?.online ?? false ? Access.full : Access.readOnly);

  @override
  ProviderListenable<ChatViewState> get view =>
      mirrorChatControllerProvider(id);

  /// Its records too, on their way from [deviceId].
  @override
  late final ProviderListenable<CopyProgress?> progress = Provider.autoDispose(
    (ref) =>
        ref.watch(_copyProgress) ??
        switch (ref.watch(_loaded)) {
          final percent? => (
            direction: TransferDirection.download,
            percent: percent,
          ),
          null => null,
        },
  );

  late final _loaded = mirrorLoadsProvider.select((chats) => chats[id]);

  @override
  late final ProviderListenable<TurnDriver?> driver = Provider.autoDispose(
    (ref) => ref.watch(access) == Access.full
        ? ref.watch(mirrorChatControllerProvider(id).notifier)
        : null,
  );

  @override
  Null get hosted => null;

  @override
  Null workspace({required String? project}) => null;

  @override
  ({Workspace workspace, String root}) files({required String? project}) => (
    workspace: _ref.read(remoteWorkspaceProvider(id)),
    root: RemoteWorkspace.root,
  );

  @override
  SubAgentRecords subAgent(String agentId) =>
      MirroredSubAgentRecords(_ref.read(syncHubProvider), id, agentId);

  @override
  Future<Uint8List?> readResource(String name) =>
      _ref.read(syncHubProvider).resourceBytes(id, name);

  @override
  Future<String?> readPlan() => _ref.read(syncHubProvider).planText(id);
}

/// A paired device's chat as the sync hub lists it; null for this one's.
final _entryProvider = Provider.family<RemoteChatEntry?, String>(
  (ref, id) => ref.watch(
    remoteChatsProvider.select(
      (chats) => chats.where((chat) => chat.chatId == id).firstOrNull,
    ),
  ),
);

ProviderListenable<String?> _homeNameOf(String id) =>
    _entryProvider(id).select((entry) => entry?.deviceName);

/// What this device holds of a chat in memory, whoever runs it now: for
/// what drives or asks after one with no page in front of it. Not a
/// [DeviceChat], which says where a chat runs: a copy kept of a paired
/// device's chat is a mirror while that device is near, and what is open of
/// it here is still asked after and let go.
final class HeldChat {
  HeldChat(this._ref, this.id);

  final Ref _ref;
  final String id;

  ProviderListenable<ChatViewState> get view => chatControllerProvider(id);

  HostedChat get hosted => _ref.read(hostedChatOf(id));

  /// Whether it is held in memory. Reading [hosted] or [view] of one that is
  /// not builds its controller, and loads a conversation nobody may be
  /// looking at.
  bool get isOpen => _ref.exists(chatControllerProvider(id));

  /// [hosted], where it is open.
  HostedChat? get openHosted => isOpen ? hosted : null;

  /// Whether a turn of its own runs; false where it is not open.
  bool get isRunning => isOpen && _ref.read(view).isRunning;

  /// Let it go where it is open, to be read from disk again when next
  /// asked for: what it held is no longer what the disk says.
  void reload() {
    if (isOpen) _ref.invalidate(chatControllerProvider(id));
  }
}

final heldChatProvider = Provider.family<HeldChat, String>(HeldChat.new);

final deviceChatProvider = Provider.family<DeviceChat, String>((ref, id) {
  final paired = ref.watch(
    _entryProvider(id).select(
      (entry) => entry == null
          ? null
          : (deviceId: entry.deviceId, copied: entry.local),
    ),
  );
  return switch (paired) {
    null => LocalChat(ref, id),
    (copied: true, deviceId: _) => CopiedChat(ref, id),
    (copied: false, :final deviceId) => MirroredChat(ref, id, deviceId),
  };
});

/// A chat's view, whichever it is.
final chatViewProvider = Provider.family<ChatViewState, String>(
  (ref, id) => ref.watch(ref.watch(deviceChatProvider(id)).view),
);
