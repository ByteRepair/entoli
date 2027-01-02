import "dart:convert";
import "dart:io";

import "package:flutter/foundation.dart" show visibleForTesting;
import "package:path/path.dart" as p;
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/artifact_style.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/content_type.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;
import "package:entoli_core/model/workspace.dart" show confinedPath;

const _versionQuery = "__entoli_version";

/// A remote artifact staged for this server: the directory served and the
/// entry file a refreshed zip must still contain.
class MountedArtifact {
  const MountedArtifact({
    required this.project,
    required this.dir,
    required this.entryFile,
  });

  final String? project;
  final String dir;
  final String entryFile;
}

/// Serves published artifacts over HTTP on a loopback port for both the
/// desktop browser and the phones' in-app WebView. One instance serves the
/// whole app session; HTML responses get the base stylesheet and the
/// live-reload script injected at serve time.
class ArtifactServer {
  ArtifactServer._(this._config, this._revisions);

  late HttpServer _server;

  /// Kept apart from [_server]: a closed server no longer says its port.
  late int _port;
  final AppConfig _config;
  final ArtifactRevisions _revisions;
  Future<void>? _rebinding;
  var _stopped = false;

  /// Staged remote artifacts, one per chat and artifact, keyed by those ids.
  final Map<(String, String), MountedArtifact> _mounts = {};

  static Future<ArtifactServer> start({
    required AppConfig config,
    required ArtifactRevisions revisions,
  }) async {
    final instance = ArtifactServer._(config, revisions);
    await instance._bind(0);
    return instance;
  }

  Future<void> _bind(int port) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _port = _server.port;
    _server.listen(
      _handle,
      onError: (Object e) => logFailure("artifact", "server error", e),
    );
  }

  /// Binds again where nothing answers on the port. iOS takes a suspended
  /// app's listening socket without the server's stream ever closing
  /// (dart-lang/sdk#63168), so a probe is the only way to tell. The same port
  /// keeps open pages and their live reload working; another where it is taken.
  Future<void> ensureListening() =>
      _rebinding ??= _rebindIfDead().whenComplete(() => _rebinding = null);

  /// Never throws: a failed rebind is logged and the next call tries again.
  Future<void> _rebindIfDead() async {
    if (_stopped || await _answers()) return;
    final port = _port;
    logFailure("artifact", "server stopped answering on $port, binding again");
    try {
      await _server.close(force: true);
    } catch (e) {
      logFailure("artifact", "could not close the dead listener", e);
    }
    // A stop while the probe ran must not leave a listener behind.
    if (_stopped) return;
    try {
      try {
        await _bind(port);
      } on SocketException catch (e) {
        logFailure("artifact", "port $port taken, binding another", e);
        await _bind(0);
      }
    } catch (e) {
      logFailure("artifact", "could not bind the server again", e);
      return;
    }
    if (_stopped) await _server.close(force: true);
  }

  Future<bool> _answers() async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        _port,
        timeout: const Duration(milliseconds: 500),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  String get baseUrl => "http://127.0.0.1:$_port";

  /// The URL that opens [entryFile] from the artifact in [project].
  String urlFor({
    String? project,
    required String chatId,
    required String artifactId,
    required String entryFile,
  }) =>
      "$baseUrl/${Uri.encodeComponent(project ?? defaultProjectDir)}/"
      "${Uri.encodeComponent(chatId)}/${Uri.encodeComponent(artifactId)}/"
      "${entryFile.split("/").map(Uri.encodeComponent).join("/")}";

  /// Serve [dir] for this artifact instead of its local cache directory, and
  /// bump its revision so an already-open page reloads. A chat one project
  /// earlier is replaced, not kept beside it: an artifact has one mount.
  void mount({
    String? project,
    required String chatId,
    required String artifactId,
    required String dir,
    required String entryFile,
  }) {
    final key = ArtifactRevisions.key(
      project: project,
      chatId: chatId,
      artifactId: artifactId,
    );
    _mounts[(chatId, artifactId)] = MountedArtifact(
      project: project,
      dir: dir,
      entryFile: entryFile,
    );
    _revisions.bump(key);
  }

  /// The staged mount for [chatId]'s [artifactId], if one is open here.
  MountedArtifact? mountOf({
    required String chatId,
    required String artifactId,
  }) => _mounts[(chatId, artifactId)];

  /// Drop a staged mount when this artifact is opened from its local directory.
  void unmount({required String chatId, required String artifactId}) =>
      _mounts.remove((chatId, artifactId));

  Future<void> _handle(HttpRequest request) async {
    final response = request.response
      ..headers.set(HttpHeaders.cacheControlHeader, "no-store");
    try {
      await _serve(request, response);
    } catch (e) {
      logFailure("artifact", "could not serve ${request.uri.path}", e);
      try {
        response
          ..statusCode = HttpStatus.internalServerError
          ..write("Could not serve the artifact.");
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> _serve(HttpRequest request, HttpResponse response) async {
    final segments = request.uri.pathSegments;
    if (segments.length < 3) return _notFound(response, request.uri.path);

    final projectSegment = segments[0];
    final chatId = segments[1];
    final artifactId = segments[2];
    final relative = segments.sublist(3);
    if (!_isSafeSegment(projectSegment) ||
        !_isSafeSegment(chatId) ||
        !_isSafeSegment(artifactId) ||
        relative.any((s) => !_isSafeSegment(s))) {
      return _notFound(response, request.uri.path);
    }

    final project = projectSegment == defaultProjectDir ? null : projectSegment;
    final key = ArtifactRevisions.key(
      project: project,
      chatId: chatId,
      artifactId: artifactId,
    );

    if (request.uri.queryParameters[_versionQuery] == "1") {
      response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType("text", "plain", charset: "utf-8")
        ..write(_revisions.versionOf(key));
      await response.close();
      return;
    }

    if (relative.isEmpty) return _notFound(response, request.uri.path);
    final mount = _mounts[(chatId, artifactId)];
    final rootDir =
        mount != null && (mount.project ?? defaultProjectDir) == projectSegment
        ? mount.dir
        : _artifactDir(
            project: project,
            chatId: chatId,
            artifactId: artifactId,
          );
    if (rootDir == null) return _notFound(response, request.uri.path);

    final resolved = confinedPath(_config.fs, rootDir, relative);
    if (resolved == null) return _notFound(response, request.uri.path);
    final file = _config.fs.file(resolved);
    if (!file.existsSync()) return _notFound(response, request.uri.path);

    // Read the revision before the body: a republish between the two then
    // leaves the page one reload behind rather than stamping old HTML with the
    // new revision and never reloading.
    final version = _revisions.versionOf(key);
    final type = contentTypeFor(file.path);
    final isHtml = type == "text/html";
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = isHtml
          ? ContentType("text", "html", charset: "utf-8")
          : ContentType.parse(type);

    if (isHtml) {
      final versionUrl = request.requestedUri
          .replace(
            queryParameters: {
              ...request.requestedUri.queryParameters,
              _versionQuery: "1",
            },
          )
          .toString();
      final html = injectLiveReload(
        injectBaseStyles(await file.readAsString()),
        versionUrl: versionUrl,
        version: version,
      );
      response.add(utf8.encode(html));
    } else {
      response.add(await file.readAsBytes());
    }
    await response.close();
  }

  String? _artifactDir({
    String? project,
    required String chatId,
    required String artifactId,
  }) {
    try {
      return _config.artifactDir(chatId, artifactId, project: project);
    } on ArgumentError catch (e) {
      logFailure("artifact", "bad artifact project: $project", e);
      return null;
    }
  }

  Future<void> _notFound(HttpResponse response, String path) async {
    response
      ..statusCode = HttpStatus.notFound
      ..write("Not found: $path");
    await response.close();
  }

  bool _isSafeSegment(String segment) =>
      segment.isNotEmpty &&
      segment != "." &&
      segment != ".." &&
      !segment.contains("/") &&
      !segment.contains("\\") &&
      !segment.contains("\x00") &&
      segment == p.basename(segment);

  Future<void> stop() {
    _stopped = true;
    return _server.close(force: true);
  }

  /// What iOS does to a suspended app: the listener gone, the server not told.
  @visibleForTesting
  Future<void> dropListener() => _server.close(force: true);
}
