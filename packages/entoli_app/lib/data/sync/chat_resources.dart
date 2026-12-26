import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/protocol.dart";

import "artifact_bytes.dart";
import "paired_chats.dart";
import "peer_requests.dart";
import "peers.dart";
import "resource_transfers.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A chat's bytes, both ends: what a mirror asks its home device for — an
/// attachment, an artifact, the plan — and a kept chat's files, each served
/// as a run of chunks over [ResourceTransfers].
class ChatResources implements ArtifactBytes, SyncFeature {
  ChatResources(this._host, this._chats, this._transfers);

  final SyncHost _host;
  final PairedChats _chats;
  final ResourceTransfers _transfers;

  /// An artifact travels as one zip of its files under this. The `/` keeps
  /// the name out of `resourceName`'s alphabet, so an attachment can never
  /// land here.
  static const _artifactPrefix = ".artifacts/";

  /// The chat's `PLAN.md`, under a name no attachment can have either. An
  /// older home device reads it as an attachment it lacks and answers null.
  static const _planResource = ".plan/PLAN.md";

  /// A file of a chat kept offline, by its path in `ChatFiles`.
  static const _copyPrefix = ".copy/";

  static String artifactName(String artifactId) =>
      "$_artifactPrefix$artifactId";

  static String copyName(String path) => "$_copyPrefix$path";

  /// An attachment of a mirrored chat: from the cache, or over the wire and
  /// into it. The policy lives beside the cache rather than at the page
  /// drawing the image, so no second caller can get the steps wrong.
  Future<Uint8List?> bytes(String chatId, String resource) async {
    final cache = _chats.byteCache;
    final cached = cache.get(chatId, resource);
    if (cached != null) return cached;
    final version = cache.versionOf(chatId, resource);
    final bytes = await fetch(chatId, resource);
    if (bytes != null) cache.putIfCurrent(chatId, resource, bytes, version);
    return bytes;
  }

  Future<Uint8List?> fetch(String chatId, String resource) => _transfers.fetch(
    _chats.hostOf(chatId),
    chatId,
    resource,
    timeout: PeerRequests.answerTime,
  );

  /// One zip of the artifact's files, cached like an attachment.
  @override
  Future<Uint8List?> artifactBytes(String chatId, String artifactId) =>
      bytes(chatId, artifactName(artifactId));

  /// Fetched fresh rather than cached: it changes as the turn works through
  /// it, and the caller asks again when it might have.
  Future<String?> planText(String chatId) async {
    final bytes = await fetch(chatId, _planResource);
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  /// A kept chat's file may be large, and nothing waits behind it.
  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    if (message case SyncResourceRequest(
      :final id,
      :final chatId,
      :final resource,
    )) {
      final served = _serve(peer, id, chatId, resource);
      if (resource.startsWith(_copyPrefix)) {
        unawaited(served);
      } else {
        await served;
      }
    } else {
      throw ArgumentError.value(message, "message", "not a resource's");
    }
  }

  /// [resource] of [chatId] to [peer], or nothing where it may not have it.
  Future<void> _serve(
    LivePeer peer,
    String id,
    String chatId,
    String resource,
  ) async {
    Uint8List? bytes;
    void Function(int bytes)? onProgress;
    final repo = _host.repo;
    if (resource.startsWith(_copyPrefix)) {
      final path = resource.substring(_copyPrefix.length);
      onProgress = (sent) => _chats.transfers.crossed(chatId, path, sent);
      bytes = await _chats.offline.read(peer.deviceId, chatId, path);
    } else if (repo != null && peer.subscriptions.contains(chatId)) {
      bytes = switch (resource) {
        _planResource => switch (await repo.readPlan(chatId)) {
          final plan? => utf8.encode(plan),
          null => null,
        },
        _ when resource.startsWith(_artifactPrefix) =>
          await repo.readArtifactZip(
            chatId,
            resource.substring(_artifactPrefix.length),
          ),
        _ => await repo.readResource(chatId, resource),
      };
    }
    await _transfers.send(peer, id, bytes, onProgress: onProgress);
  }
}
