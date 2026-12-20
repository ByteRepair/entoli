import "dart:convert";

import "package:clock/clock.dart";
import "package:file/file.dart";

import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "../../model/mcp_server_config.dart";
import "protocol/mcp_protocols.dart";
import "protocol/mcp_session.dart";

/// Which older protocol version each server was found to speak, kept in a
/// file so the next connection asks in that version first. A server that
/// speaks the preferred one is asked in it first anyway, and has no entry.
///
/// An entry is dropped once the server may speak a newer version: it or the
/// app was updated, its configuration changed, or a week has passed.
class McpVersionMemory {
  McpVersionMemory(this._fs, this._path, {required this.appVersion})
    : _writer = RenameWriter(_fs);

  final FileSystem _fs;
  final String _path;
  final String appVersion;
  final RenameWriter _writer;

  late final Future<Map<String, _SpokenVersion>> _entries = _load();

  /// The version to ask [server] in first, or null for the usual order.
  Future<String?> versionOf(McpServerConfig server) async {
    final entry = (await _entries)[server.id];
    return entry != null && entry.holdsFor(server, appVersion)
        ? entry.version
        : null;
  }

  /// Keeps the older version [agreed] on with [server], where it refused the
  /// newer ones.
  Future<void> learn(McpServerConfig server, McpAgreement agreed) async {
    final (:session, :newerRefused) = agreed;
    final version = session.version;
    if (version == mcpProtocols.first.version) return forget(server.id);
    final entries = await _entries;
    final release = session.discovery.server?.version;
    if (await versionOf(server) != version) {
      if (!newerRefused) return;
      entries[server.id] = _SpokenVersion(
        version: version,
        server: server,
        release: release,
        appVersion: appVersion,
        checkedAt: clock.now(),
      );
      return _save(entries);
    }
    // An updated server may speak a newer version, which only asking in the
    // usual order finds out.
    if (entries[server.id]?.release != release) return forget(server.id);
  }

  Future<void> forget(String id) async {
    final entries = await _entries;
    if (entries.remove(id) != null) await _save(entries);
  }

  Future<Map<String, _SpokenVersion>> _load() async {
    try {
      final file = _fs.file(_path);
      if (!file.existsSync()) return {};
      final json = jsonDecode(await file.readAsString()) as Map;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          "$key": ?_SpokenVersion.fromJson(value),
      };
    } on Object catch (e) {
      logFailure("mcp", "the servers' versions could not be read", e);
      return {};
    }
  }

  Future<void> _save(Map<String, _SpokenVersion> entries) async {
    try {
      await _writer.write(_path, jsonEncode(entries));
    } on Object catch (e) {
      logFailure("mcp", "the servers' versions could not be kept", e);
    }
  }
}

/// The version one server spoke, and what that was true of.
class _SpokenVersion {
  const _SpokenVersion({
    required this.version,
    required this.server,
    required this.release,
    required this.appVersion,
    required this.checkedAt,
  });

  static _SpokenVersion? fromJson(Object? json) {
    if (json is! Map) return null;
    final server = McpServerConfig.fromJson(json["server"]);
    final checkedAt = DateTime.tryParse("${json["checkedAt"]}");
    if (server == null || checkedAt == null) return null;
    return _SpokenVersion(
      version: "${json["version"]}",
      server: server,
      release: jsonAs<String>(json["release"]),
      appVersion: "${json["appVersion"]}",
      checkedAt: checkedAt,
    );
  }

  /// How long it is taken for true: a server need not change its release
  /// when it changes.
  static const _lasts = Duration(days: 7);

  final String version;
  final McpServerConfig server;

  /// The server's own version, as it last gave it.
  final String? release;
  final String appVersion;
  final DateTime checkedAt;

  bool holdsFor(McpServerConfig server, String appVersion) {
    final age = clock.now().difference(checkedAt);
    return this.server == server &&
        this.appVersion == appVersion &&
        !age.isNegative &&
        age < _lasts;
  }

  Map<String, Object?> toJson() => {
    "version": version,
    "server": server.toJson(),
    "release": ?release,
    "appVersion": appVersion,
    "checkedAt": checkedAt.toIso8601String(),
  };
}
