import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:archive/archive.dart";
import "package:file/local.dart";

import "../../data/sync/artifact_bytes.dart"
    show ArtifactBytes, RepublishedArtifact;
import "artifact_server.dart" show ArtifactServer;
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/store/zip.dart" show extractInto;

/// The mirror-side half of opening a remote artifact: the bytes come off the
/// sync channel and are written to a real temporary directory, so every
/// platform viewer is the one the local artifact already had. Member names
/// came from wherever the zip was made, which [extractInto] holds inside the
/// temp root.
Future<String> unzipRemoteArtifact(Uint8List bytes) async {
  final dir = await Directory.systemTemp.createTemp("entoli-artifact");
  await extractInto(
    const LocalFileSystem(),
    ZipDecoder().decodeBytes(bytes),
    dir.path,
  );
  return dir.path;
}

/// Fetches an artifact of a mirrored chat and stages it in a temp directory,
/// answering where it landed or null where the fetch or the zip came up
/// short; the previous directory for the same chat and artifact goes only once
/// the next is in place, an external viewer possibly still reading it.
class RemoteArtifacts {
  /// The one call into the hub is [ArtifactBytes.artifactBytes], which keeps
  /// this testable without a hub on a loopback under it.
  RemoteArtifacts(ArtifactBytes hub) : _hub = hub;

  final ArtifactBytes _hub;

  /// The staged directories by chat and artifact: the newest replaces the
  /// older, and [dispose] removes what remains when the session goes.
  final _staged = <String, String>{};

  Future<String?> fetch(
    String chatId,
    String artifactId, {
    required String entryFile,
  }) async {
    final bytes = await _hub.artifactBytes(chatId, artifactId);
    if (bytes == null || bytes.isEmpty) return null;
    final dir = await unzipRemoteArtifact(bytes);
    final key = "$chatId/$artifactId";
    // The entry file is checked before the old directory goes, so a zip
    // missing it costs nothing that was already on screen.
    final usable = File("$dir/$entryFile").existsSync();
    if (usable) {
      final previous = _staged[key];
      _staged[key] = dir;
      if (previous != null) unawaited(_discard(previous));
    } else {
      unawaited(_discard(dir));
    }
    return usable ? dir : null;
  }

  /// Forget and delete a directory this class staged.
  void discard(String dir) {
    _staged.removeWhere((_, staged) => staged == dir);
    unawaited(_discard(dir));
  }

  Future<void> dispose() async {
    final dirs = [..._staged.values];
    _staged.clear();
    await Future.wait([for (final dir in dirs) _discard(dir)]);
  }

  Future<void> _discard(String dir) => Directory(dir)
      .delete(recursive: true)
      .then((_) {}, onError: (Object e) => logFailure("open", "$e"));
}

/// The mirror's half of artifacts: stages a fetched zip for an open and keeps
/// a mounted copy in step with republishes at its home device. Work for one
/// chat and artifact runs in order, so an open and a refresh cannot replace
/// each other's directory; a refresh bumps the revision, which makes the
/// injected page script reload. An artifact that is not mounted is left for
/// the next open to fetch.
class MirroredArtifacts {
  MirroredArtifacts(
    this._server,
    ArtifactBytes hub, {
    required Stream<RepublishedArtifact> republished,
  }) : _remote = RemoteArtifacts(hub) {
    _subscription = republished.listen(_onRepublished);
  }

  final ArtifactServer _server;
  final RemoteArtifacts _remote;
  late final StreamSubscription<RepublishedArtifact> _subscription;
  final _queue = KeyedQueue();
  final _pendingRefresh = <String>{};
  var _disposed = false;

  static String _key(String chatId, String artifactId) => "$chatId/$artifactId";

  /// Fetch [artifactId]'s zip and mount it for [entryFile]; null where the zip
  /// or its entry file is not there.
  Future<String?> open({
    String? project,
    required String chatId,
    required String artifactId,
    required String entryFile,
  }) => _queue.run(_key(chatId, artifactId), () async {
    final dir = await _remote.fetch(chatId, artifactId, entryFile: entryFile);
    if (dir == null) return null;
    if (_disposed) {
      _remote.discard(dir);
      return null;
    }
    _server.mount(
      project: project,
      chatId: chatId,
      artifactId: artifactId,
      dir: dir,
      entryFile: entryFile,
    );
    return dir;
  });

  /// Refetch [chatId]'s mounted [artifactId] and remount it, if it is mounted.
  Future<void> refresh(String chatId, String artifactId) =>
      _queue.run(_key(chatId, artifactId), () => _refresh(chatId, artifactId));

  void _onRepublished(RepublishedArtifact event) {
    if (_disposed) return;
    final key = _key(event.chatId, event.artifactId);
    if (!_pendingRefresh.add(key)) return;
    unawaited(
      _queue.run(key, () async {
        _pendingRefresh.remove(key);
        if (_disposed) return;
        await _refresh(event.chatId, event.artifactId);
      }),
    );
  }

  Future<void> _refresh(String chatId, String artifactId) async {
    try {
      final mount = _server.mountOf(chatId: chatId, artifactId: artifactId);
      if (mount == null) return;
      final dir = await _remote.fetch(
        chatId,
        artifactId,
        entryFile: mount.entryFile,
      );
      if (dir == null) {
        logFailure(
          "artifact",
          "could not refresh mirrored artifact $artifactId in $chatId",
        );
        return;
      }
      if (_disposed) {
        _remote.discard(dir);
        return;
      }
      final current = _server.mountOf(chatId: chatId, artifactId: artifactId);
      if (!identical(current, mount)) {
        _remote.discard(dir);
        return;
      }
      _server.mount(
        project: mount.project,
        chatId: chatId,
        artifactId: artifactId,
        dir: dir,
        entryFile: mount.entryFile,
      );
    } catch (e) {
      logFailure(
        "artifact",
        "could not refresh mirrored artifact $artifactId in $chatId",
        e,
      );
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _subscription.cancel();
    await _remote.dispose();
  }
}
