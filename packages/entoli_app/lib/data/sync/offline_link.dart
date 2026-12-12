import "dart:typed_data";

import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "copy_transfers.dart";

/// What keeping chats offline needs of the hub: the connected devices, by
/// id, and the chats this one has open.
abstract interface class OfflineLink {
  Iterable<String> get online;

  /// How far each copy's files have got, as the pages show it.
  CopyTransfers get transfers;

  Future<void> send(String peerId, SyncMessage message);

  /// [request], built with its id, and the peer's answer to it: null where
  /// the peer went away first.
  Future<SyncCopyIndex?> ask(
    String peerId,
    SyncMessage Function(String requestId) request,
  );

  /// The peer's file at [path] of a chat the two keep; null where it has
  /// none to give.
  Future<Uint8List?> fetch(String peerId, String chatId, String path);

  /// Whether [chatId] is on [peerId], as far as this device knows.
  bool isHome(String peerId, String chatId);

  /// Whether a turn is running here in [chatId], and when it no longer is.
  bool isBusy(String chatId);
  Future<void> idle(String chatId);

  /// [chatId] was rewritten on disk: what has it open reads it again.
  void reload(String chatId);

  /// Make [settings] this device's [project]'s, wherever they are shown.
  Future<void> writeProject(String? project, ProjectSettings settings);

  /// Which chats are kept here, or which of those are in use, changed.
  void copiesChanged();
}
