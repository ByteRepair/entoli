import "dart:convert";
import "dart:io";

import "package:path/path.dart" as p;
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/artifact_style.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/content_type.dart";
import "package:entoli_core/model/project.dart" show defaultProjectDir;

/// Serves published artifacts over HTTP on a loopback port for both the
/// desktop browser and the phones' in-app WebView. One instance serves the
/// whole app session; HTML responses get the base stylesheet and the
/// live-reload script injected at serve time.
class ArtifactServer {
  ArtifactServer._(this._server, this._config, this._revisions);

  final HttpServer _server;
  final AppConfig _config;
  final ArtifactRevisions _revisions;

  /// Staged remote artifacts, keyed by [ArtifactRevisions.key].
  final Map<String, String> _mounts = {};

  static Future<ArtifactServer> start({
    required AppConfig config,
    required ArtifactRevisions revisions,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = ArtifactServer._(server, config, revisions);
    server.listen(instance._handle);
    return instance;
  }

  String get baseUrl => "http://127.0.0.1:${_server.port}";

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
  /// bump its revision so an already-open page reloads.
  void mount({
    String? project,
    required String chatId,
    required String artifactId,
    required String dir,
  }) {
    final key = ArtifactRevisions.key(
      project: project,
      chatId: chatId,
      artifactId: artifactId,
    );
    _mounts[key] = dir;
    _revisions.bump(key);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response
      ..headers.set(HttpHeaders.cacheControlHeader, "no-store");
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

    if (request.uri.queryParameters.containsKey("__entoli_version")) {
      response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.parse("text/plain; charset=utf-8")
        ..write(_revisions.versionOf(key));
      await response.close();
      return;
    }

    if (relative.isEmpty) return _notFound(response, request.uri.path);
    final rootDir =
        _mounts[key] ??
        _artifactDir(project: project, chatId: chatId, artifactId: artifactId);
    if (rootDir == null) return _notFound(response, request.uri.path);

    // Decoding happens before this check, so an encoded `..` is held to the
    // artifact root here.
    final resolved = p.normalize(p.joinAll([rootDir, ...relative]));
    final file = File(resolved);
    if (!p.isWithin(rootDir, resolved) || !file.existsSync()) {
      return _notFound(response, request.uri.path);
    }

    final type = contentTypeFor(file.path);
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.parse(type);

    if (type == "text/html") {
      final versionUrl = request.uri
          .replace(
            queryParameters: {
              ...request.uri.queryParameters,
              "__entoli_version": "1",
            },
          )
          .toString();
      final html = injectLiveReload(
        injectBaseStyles(await file.readAsString()),
        versionUrl: versionUrl,
        version: _revisions.versionOf(key),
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
    } on ArgumentError {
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
      !segment.contains("\x00");

  Future<void> stop() => _server.close(force: true);
}
