import "dart:async";
import "dart:typed_data";

import "package:entoli_core/model/chat_log.dart" show ChatRecord;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/keys.dart" show SettingKeys;
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/store/chat_files.dart";

import "offline_copies.dart";
import "offline_copy.dart";
import "offline_home.dart";
import "offline_link.dart";
import "peers.dart";
import "sync_feature.dart";

/// Where chats kept offline go, and whether one that does not say is kept.
class OfflineStorage {
  const OfflineStorage({
    required this.files,
    required this.ledger,
    required this.byDefault,
    this.maxByDefault = SettingKeys.keepOfflineMaxBytes,
  });

  final ChatFiles files;
  final OfflineCopyLedger ledger;
  final bool Function() byDefault;

  /// The bytes a chat of this device's may come to, files and all, and still
  /// be kept by a device it does not tell to.
  final int maxByDefault;
}

/// Chats kept for when their device is away, both ways: this device's as
/// others keep them, and others' as it does. With none kept, nothing here
/// does anything.
class OfflineChats implements SyncFeature {
  OfflineChats(ChatRepository repo, OfflineStorage storage, OfflineLink link)
    : _link = link,
      _home = OfflineHome(
        repo,
        storage.files,
        link,
        maxByDefault: storage.maxByDefault,
      ),
      _copies = OfflineCopies(
        repo,
        storage.files,
        storage.ledger,
        link,
        byDefault: storage.byDefault,
      );

  OfflineChats.none() : _link = null, _home = null, _copies = null;

  final OfflineLink? _link;
  final OfflineHome? _home;
  final OfflineCopies? _copies;

  /// The chats kept here, listed though no device is connected yet.
  Future<void> load() async => _copies?.load();

  Iterable<OfflineCopy> get kept => _copies?.kept ?? const [];

  OfflineCopy? copyOf(String chatId) => _copies?[chatId];

  /// What the copy of [chatId] kept here and its home device's log begin
  /// alike with; empty where none is kept.
  Future<List<ChatRecord>> sharedLog(String chatId) async =>
      await _copies?.sharedLog(chatId) ?? const [];

  /// Whether [chatId] is its copy here for now, rather than its mirror.
  bool inUse(String chatId) => _copies?.inUse(chatId) ?? false;

  /// Deleted here, and waiting to be where it lives.
  bool isDeleted(String chatId) => _copies?.isDeleted(chatId) ?? false;

  /// [peerId] is up, and is told which of this device's [chats] to keep.
  Future<void> tellWhatToKeep(String peerId, List<ChatState> chats) async =>
      _home?.greet(peerId, chats);

  /// [peerId] is up, and these are its chats.
  void connected(String peerId, Iterable<String> chatIds) =>
      _copies?.greet(peerId, chatIds);

  /// Bring the copy of [peerId]'s [chatId] up to date, or make or drop it.
  void refresh(String peerId, String chatId) =>
      _copies?.refresh(peerId, chatId);

  /// Neither request is waited for: both take the peer's answers, which are
  /// behind them in its queue.
  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case final SyncCopyRequest request:
        unawaited(_serve(peer.deviceId, request));
      case SyncCopyStale(:final chatId):
        if (_link?.isHome(peer.deviceId, chatId) ?? false) {
          refresh(peer.deviceId, chatId);
        }
      default:
        throw ArgumentError.value(message, "message", "not a kept chat's");
    }
  }

  Future<void> _serve(String peerId, SyncCopyRequest request) async =>
      _home?.serve(peerId, request);

  /// A file of a chat kept by either of the two devices.
  Future<Uint8List?> read(String peerId, String chatId, String path) async =>
      await _home?.read(peerId, chatId, path) ??
      await _copies?.read(peerId, chatId, path);

  /// Whether [event] is about a copy here, rather than this device's own.
  bool heard(RepoEvent event) {
    if (_copies?.heard(event) ?? false) return true;
    _home?.heard(event);
    return false;
  }

  /// The settings a paired device's project has here, where any chat of it
  /// is kept.
  ProjectSettings? settingsOf(ProjectRef project) =>
      _copies?.settingsOf(project);

  /// Whether there were any to change.
  Future<bool> writeSettings(ProjectRef project, ProjectSettings to) async =>
      await _copies?.writeSettings(project, to) ?? false;

  void disconnected(String peerId) => _home?.gone(peerId);

  Future<void> goneFrom(String peerId, String chatId) async =>
      _copies?.goneFrom(peerId, chatId);

  /// [peerId] is unpaired, and everything kept of it goes.
  Future<void> forget(String peerId) async => _copies?.forget(peerId);

  /// Every peer is gone: once nothing of theirs is still being written.
  Future<void> settled() async {
    await _copies?.settled();
    await _home?.settled();
  }
}
