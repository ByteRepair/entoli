import "dart:async";

import "package:entoli_core/model/chat_log.dart" show ChatRecord, chatFrom;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart"
    show CardStates, Chat, ChatState, ToolApproval;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/sub_agents.dart" show RunningSubAgent;
import "package:entoli_core/model/sync/protocol.dart"
    show SyncAsk, SyncChatSnapshot, SyncSteering;
import "package:entoli_core/store/chat_files.dart" show ChatFiles;
import "package:flutter/foundation.dart";

import "copy_transfers.dart";
import "offline_chats.dart";
import "peers.dart";
import "settings_sync.dart";
import "sync_byte_cache.dart";

/// One of a peer's chats, as this device mirrors it. RAM-only: nothing here
/// is ever written to the data directory, so no backup carries it.
class MirrorChat {
  MirrorChat({
    required this.peerId,
    required this.deviceName,
    required this.state,
  });

  final String peerId;

  /// The home device's name as the connection presented it when the mirror
  /// was created — the address book's, where one exists; else the hello's.
  /// Fallback only: the Remotes rows derive their name from [PeerState] and
  /// reach for this when the device has gone missing from it.
  final String deviceName;
  ChatState state;
  CardStates cardStates = CardStates.none;
  final List<ChatRecord> records = [];

  /// Whether its records are on their way here, from an open until the last
  /// has come or its device has gone.
  bool get isLoading => _loading;
  bool _loading = false;

  /// How many records its home device's log has, once it has said.
  int? _total;

  /// How much of it is here, of 100, while it loads.
  int? get loadPercent => !_loading
      ? null
      : switch (_total) {
          final total? when total > 0 => (records.length * 100 ~/ total).clamp(
            0,
            100,
          ),
          _ => 0,
        };

  /// The state the last open went out with, so the snapshot answering it does
  /// not undo a state diff that arrived while the open was on its way.
  ChatState? _openedWith;

  /// Asked for from its home device, from what is held of it.
  void opening() {
    _loading = true;
    _total = null;
    _openedWith = state;
  }

  /// The state a snapshot answering the open leaves: [sent] where nothing
  /// moved here since the open went out, what is held otherwise, since a
  /// state diff that came after the open is newer than the snapshot.
  ChatState stateAfterOpen(ChatState sent) =>
      state == _openedWith ? sent : state;

  /// Where nothing is held, starts it from what a copy kept here shares with
  /// its home device.
  void seed(List<ChatRecord> kept) {
    if (records.isEmpty) records.addAll(kept);
  }

  /// What an open asks from: the records held, and the hash proving them.
  ({int fromLine, String? sharedHash}) get resumeAt => (
    fromLine: records.length,
    sharedHash: records.isEmpty ? null : ChatFiles.hashOfLog(records),
  );

  /// The home device answered an open: its records follow from [fromLine],
  /// any held past it being what they replace, up to [totalLines]. A build
  /// before [SyncChatSnapshot.totalLines] says neither, and what it sends
  /// then is all there is.
  void answered({int? fromLine, int? totalLines}) {
    final from = fromLine ?? records.length;
    if (from < records.length) records.removeRange(from, records.length);
    _total = totalLines ?? records.length;
    _settle();
  }

  void appended(List<ChatRecord> more) {
    records.addAll(more);
    _settle();
  }

  /// What was on its way is not coming.
  void stopped() => _loading = false;

  void _settle() {
    if (_total case final total? when records.length >= total) {
      _loading = false;
    }
  }

  Chat get chat => chatFrom(state, records).copyWith(cardStates: cardStates);

  /// The turn, as the home device last reported it. None of this is in the
  /// log — a running turn, a command waiting to be allowed, a question
  /// waiting to be answered — so it arrives as its own message.
  bool running = false;
  bool holding = false;
  List<ToolApproval> approvals = const [];
  List<SyncAsk> asks = const [];
  String? status;
  String? retry;
  List<RunningSubAgent> runningSubAgents = const [];
  List<SyncSteering> steering = const [];
  List<String> calls = const [];

  final Map<String, List<ChatRecord>> subAgents = {};

  @override
  String toString() => "MirrorChat(${state.id}, ${records.length} records)";
}

/// What the sidebar's Remotes section draws: one remote chat with who owns
/// it and whether the connection to them is up.
class RemoteChatEntry {
  const RemoteChatEntry({
    required this.chatId,
    required this.deviceId,
    required this.deviceName,
    required this.state,
    required this.online,
    this.running = false,
    this.omada = false,
    this.kept = false,
    this.local = false,
  });

  final String chatId;
  final String deviceId;
  final String deviceName;
  final ChatState state;
  final bool online;

  /// Whether a turn runs in it on its home device.
  final bool running;

  /// Whether the chat's project runs Omada on its home device.
  final bool omada;

  final bool kept;

  /// Whether that copy is the chat for now: read, written and run here.
  final bool local;

  bool get usable => online || local;

  bool get openable => online || kept;

  ProjectRef get project => (device: deviceId, project: state.project);

  /// By value, so a rebuild that produced the same rows is not a change. The
  /// list is rebuilt from every message that touches a mirror, and without
  /// this each ping-sized nudge repainted the sidebar and the open page.
  @override
  bool operator ==(Object other) =>
      other is RemoteChatEntry &&
      other.chatId == chatId &&
      other.deviceId == deviceId &&
      other.deviceName == deviceName &&
      other.online == online &&
      other.running == running &&
      other.omada == omada &&
      other.kept == kept &&
      other.local == local &&
      other.state == state;

  @override
  int get hashCode => Object.hash(
    chatId,
    deviceId,
    deviceName,
    online,
    running,
    omada,
    kept,
    local,
    state,
  );
}

/// The paired devices' chats as this device has them: a mirror of each, and
/// for those kept offline, which of mirror and copy the chat is for now.
class PairedChats {
  PairedChats(this._peers, this._settings);

  final SyncPeers _peers;

  /// Holds the store a mirror's settings replica lives in, so it can go with
  /// the chat.
  final SettingsSync _settings;

  OfflineChats offline = OfflineChats.none();

  final transfers = CopyTransfers();

  /// The mirrors whose records are on their way, each with how far it has
  /// got of 100.
  final loads = ValueNotifier<Map<String, int>>(const {});

  /// By chat id. Survives a disconnect as a stale snapshot; a reconnect
  /// replaces it wholesale with fresh data.
  final _mirrors = <String, MirrorChat>{};

  final _omadaProjects = <String, Set<String>>{};

  /// Mirrored attachments, held only as long as the mirror is, rather than
  /// beside the page that shows them, so that a mirror going takes its
  /// megabytes with it.
  final byteCache = SyncByteCache();

  /// The Remotes section of the sidebar: one entry per mirrored chat, flat,
  /// rebuilt whenever anything under it moves.
  final entries = ValueNotifier<List<RemoteChatEntry>>(const []);

  final _updates = StreamController<String>.broadcast();

  Stream<String> get updates => _updates.stream;

  MirrorChat? operator [](String chatId) => _mirrors[chatId];

  /// [chatId]'s mirror where that is the chat, rather than its copy here.
  MirrorChat? mirrorInUse(String chatId) =>
      offline.inUse(chatId) ? null : _mirrors[chatId];

  LivePeer? hostOf(String chatId) => switch (_mirrors[chatId]) {
    final mirror? => _peers[mirror.peerId],
    null => null,
  };

  bool isOf(String peerId, String chatId) => _mirrors[chatId]?.peerId == peerId;

  List<String> of(String peerId) => [
    for (final MapEntry(key: chatId, value: mirror) in _mirrors.entries)
      if (mirror.peerId == peerId) chatId,
  ];

  /// Apply [change] to the mirror [peerId] is talking about, and tell whoever
  /// is watching. The ownership check is here rather than in each caller: a
  /// peer may only speak about the chats it is the home device for. Answers
  /// the mirror where the peer owned the chat, null where it did not.
  MirrorChat? change(
    String peerId,
    String chatId,
    void Function(MirrorChat mirror) change,
  ) {
    if (!isOf(peerId, chatId)) return null;
    final mirror = _mirrors[chatId]!;
    change(mirror);
    relist();
    touch(chatId);
    return mirror;
  }

  /// A fresh listing from [peer]. Mirrors of it not in the list go; those in
  /// it are added or refreshed, keeping the records already held. Which were
  /// added.
  Set<String> listed(
    LivePeer peer,
    Iterable<ChatState> chats, {
    required Iterable<String> omadaProjects,
  }) {
    final peerId = peer.deviceId;
    _omadaProjects[peerId] = omadaProjects.toSet();
    final ids = {for (final chat in chats) chat.id};
    for (final chatId in of(peerId)) {
      if (!ids.contains(chatId)) drop(peerId, chatId);
    }
    final added = <String>{};
    for (final state in chats) {
      if (offline.isDeleted(state.id)) continue;
      final mirror = _mirrors[state.id];
      if (mirror == null) {
        added.add(state.id);
        _mirrors[state.id] = MirrorChat(
          peerId: peerId,
          deviceName: peer.deviceName,
          state: state,
        );
      } else if (mirror.peerId == peerId &&
          state.updatedAt.isAfter(mirror.state.updatedAt)) {
        setState(mirror, state);
      }
    }
    relist();
    return added;
  }

  void drop(String peerId, String chatId) {
    unawaited(offline.goneFrom(peerId, chatId));
    if (!isOf(peerId, chatId)) return;
    _remove(chatId);
    byteCache.drop(chatId);
    relist();
    touch(chatId);
  }

  /// [chatId]'s mirror gone, and the replica of its settings with it.
  void _remove(String chatId) {
    final mirror = _mirrors.remove(chatId)!;
    _forgetSettings(mirror.peerId, chatId, mirror.state.project);
  }

  /// [mirror]'s state replaced by [next], the replica filed under its old
  /// project dropped where that moved: a chat's settings are filed under its
  /// project.
  void setState(MirrorChat mirror, ChatState next) {
    final was = mirror.state.project;
    mirror.state = next;
    if (was != next.project) {
      _forgetSettings(mirror.peerId, next.id, was);
    }
  }

  /// Drops the replica kept of [peerId]'s settings for [chatId] at [project]:
  /// its settings are the chat's, so they go with it or with its move.
  void _forgetSettings(String peerId, String chatId, String? project) {
    final drop = _settings.data?.remove(
      SettingAddress.chat(
        SettingsOrigin.device(peerId),
        chatId,
        project: project,
      ),
    );
    if (drop == null) return;
    unawaited(
      drop.catchError(
        (Object e) =>
            logFailure("sync", "$chatId's cached settings were not dropped", e),
      ),
    );
  }

  /// A kept chat whose device has not listed it since the app started is a
  /// mirror all the same, so that it is listed here.
  void copiesChanged() {
    for (final copy in offline.kept) {
      _mirrors[copy.state.id] ??= MirrorChat(
        peerId: copy.deviceId,
        deviceName: copy.deviceId,
        state: copy.head,
      );
    }
    [..._mirrors.keys].where(offline.isDeleted).forEach(_remove);
    relist();
  }

  void relist() {
    final next = [for (final mirror in _mirrors.values) _entryOf(mirror)];
    if (!listEquals(next, entries.value)) entries.value = next;
  }

  String _nameOf(MirrorChat mirror) =>
      _peers.states.value[mirror.peerId]?.name ?? mirror.deviceName;

  /// The name the book has for the device holding mirrored [chatId], or the
  /// mirror's creation-time name; null where [chatId] is not a mirror.
  String? deviceNameOf(String chatId) => switch (_mirrors[chatId]) {
    final mirror? => _nameOf(mirror),
    null => null,
  };

  RemoteChatEntry _entryOf(MirrorChat mirror) {
    final chatId = mirror.state.id;
    final copy = offline.copyOf(chatId);
    final local = offline.inUse(chatId);
    return RemoteChatEntry(
      chatId: chatId,
      deviceId: mirror.peerId,
      // The name is the book's, read at rebuild: a rename is one write
      // through [PeerState], and every row it names follows at the next
      // rebuild it lands in. The mirror's creation name is the fallback
      // for a device that is not in the book.
      deviceName: _nameOf(mirror),
      state: local ? copy!.head : mirror.state,
      online: _peers.hasLive(mirror.peerId),
      running: mirror.running,
      omada:
          _omadaProjects[mirror.peerId]?.contains(mirror.state.project) ??
          false,
      kept: copy != null,
      local: local,
    );
  }

  final _touched = <String>{};

  /// Says a mirror moved, once per burst. Whoever listens rebuilds the whole
  /// conversation from its records, so a turn's records, which land in
  /// bursts, are collapsed on a microtask; a loading mirror says only how far
  /// it has got until the last of it is here, since its pages arrive apart
  /// and each would replay a log longer than the last.
  void touch(String chatId) {
    _showLoad(chatId);
    if (_mirrors[chatId]?.isLoading ?? false) return;
    if (!_touched.add(chatId)) return;
    scheduleMicrotask(() {
      _touched.remove(chatId);
      if (!_updates.isClosed) _updates.add(chatId);
    });
  }

  void _showLoad(String chatId) {
    final percent = _mirrors[chatId]?.loadPercent;
    if (loads.value[chatId] == percent) return;
    loads.value = percent == null
        ? ({...loads.value}..remove(chatId))
        : {...loads.value, chatId: percent};
  }

  Future<void> dispose() async {
    _mirrors.clear();
    loads.value = const {};
    byteCache.dispose();
    entries.value = const [];
    await _updates.close();
  }
}
