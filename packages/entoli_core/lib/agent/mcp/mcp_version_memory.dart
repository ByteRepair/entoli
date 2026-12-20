import "dart:convert";

import "package:clock/clock.dart";
import "package:file/file.dart";

import "../../model/documents.dart" show RenameWriter;
import "../../model/log.dart" show logFailure;
import "../../model/mcp_server_config.dart";
import "protocol/mcp_protocols.dart";
import "protocol/mcp_session.dart";

/// Which protocol version a server was found to speak, kept in a file so the
/// next connection begins in it. A server that answers the preferred one at
/// once has no entry: only an older one, or one slow to start.
///
/// An entry is dropped once the server may speak another version: it or the
/// app was updated, its configuration changed, or a week has passed.
class McpVersionMemory {
  McpVersionMemory(this._fs, this._path, {required this.appVersion})
    : _writer = RenameWriter(_fs);

  final FileSystem _fs;
  final String _path;
  final String appVersion;
  final RenameWriter _writer;

  late final Future<Map<String, _SpokenVersion>> _entries = _load();

  /// The version [server] is known to speak, or null for the usual order.
  Future<String?> versionOf(McpServerConfig server) async {
    final entry = (await _entries)[server.id];
    return entry != null && entry.holdsFor(server, appVersion)
        ? entry.version
        : null;
  }

  /// Keeps the version [agreed] on with [server], where the next connection
  /// is worth beginning in it.
  Future<void> learn(McpServerConfig server, McpAgreement agreed) async {
    final (:session, :worthBeginning) = agreed;
    final entries = await _entries;
    final release = session.discovery.server?.version;
    if (await versionOf(server) == session.version) {
      // An updated server may speak a newer version, which only asking in the
      // usual order finds out.
      if (entries[server.id]?.release != release) await forget(server.id);
      return;
    }
    if (!worthBeginning) return forget(server.id);
    entries[server.id] = _SpokenVersion(
      version: session.version,
      server: server,
      release: release,
      appVersion: appVersion,
      checkedAt: clock.now(),
    );
    await _save(entries);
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
