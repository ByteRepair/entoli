import "dart:convert";

import "package:path/path.dart" as p;

import "../config.dart";
import "../data_node.dart";
import "../log.dart";
import "../project.dart" show defaultProjectDir;
import "address.dart";
import "setting.dart";

/// A settings document as the store keeps it: this device's `settings.json`, a
/// project's `project.json` or a chat's `meta.json`, and the replica kept of
/// each paired device's, filed under its namespace's own folder.
///
/// A chat's replica is held in memory alone, whatever the origin: a chat's
/// files are its home device's, so nothing of its settings is kept here.
class DocumentNode extends DataNode<SettingsDocument> {
  const DocumentNode(super.namespace);

  @override
  DataRetention retention(SettingAddress at) {
    if (at.origin.isHere) return DataRetention.owned;
    return at.scope == SettingScope.chat
        ? DataRetention.memory
        : DataRetention.kept;
  }

  @override
  String path(AppConfig config, SettingAddress at) {
    final origin = at.origin;
    if (!origin.isHere) checkDataName(origin.deviceId!, "device id");
    if (at.project != null) checkDataName(at.project!, "project");
    if (at.chat != null) checkDataName(at.chat!, "chat");
    return switch (at.scope) {
      SettingScope.app =>
        origin.isHere
            ? config.settingsFile
            : _replicaFile(config, at, "settings.json"),
      SettingScope.project =>
        origin.isHere
            ? config.projectSettingsFile(project: at.project)
            : _replicaFile(
                config,
                at,
                "${at.project ?? defaultProjectDir}.json",
              ),
      SettingScope.chat =>
        origin.isHere
            ? config.metaFile(_chatOf(at), project: at.project)
            : throw ArgumentError.value(
                at,
                "at",
                "a chat's settings copy is kept in memory alone",
              ),
    };
  }

  /// What the file at [at] holds now; null where there is none or the
  /// document is kept in memory alone.
  String? text(DataHost host, SettingAddress at) =>
      retention(at) == DataRetention.memory
      ? null
      : host.config.documents.read(path(host.config, at));

  @override
  SettingsDocument decode(DataHost host, String? text, SettingAddress at) {
    Map<String, Object?>? json;
    if (text != null) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) json = Map<String, Object?>.from(decoded);
      } on FormatException catch (e) {
        // The message alone: the exception's text is the file's contents.
        logFailure(
          "data",
          "a ${namespace.name} document did not parse",
          e.message,
        );
      } catch (e) {
        logFailure(
          "data",
          "a ${namespace.name} document could not be read",
          e.runtimeType,
        );
      }
    }
    return SettingsDocument(
      json: json,
      root: at.scope == SettingScope.app,
      tracking: true,
      by: at.origin.isHere ? host.deviceId : null,
    );
  }

  @override
  String encode(SettingsDocument value, SettingAddress at) =>
      jsonEncode(value.toJson());

  @override
  Future<void> write(DataHost host, SettingAddress at, String text) {
    final path = this.path(host.config, at);
    final dir = host.config.fs.directory(p.dirname(path));
    // Made before the store caches the text, without awaiting: see
    // [DataNode.write].
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return host.config.documents.write(path, text);
  }

  /// Drops [at]'s document and its file, as deleting a chat does.
  Future<void> remove(DataHost host, SettingAddress at) async {
    if (retention(at) == DataRetention.memory) return;
    final path = this.path(host.config, at);
    host.config.documents.forget(path);
    final file = host.config.fs.file(path);
    if (file.existsSync()) await file.delete();
  }

  /// This namespace's replica of [deviceId]: `sync/<deviceId>/<namespace>/`,
  /// and nothing of the device outside it.
  @override
  Future<void> forget(DataHost host, String deviceId) async {
    final config = host.config;
    final dir = p.join(config.syncDir, deviceId, namespace.name);
    final replica = config.fs.directory(dir);
    if (replica.existsSync()) {
      try {
        await replica.delete(recursive: true);
      } catch (e) {
        logFailure(
          "data",
          "the ${namespace.name} replica of $deviceId stayed",
          e,
        );
      }
    }
    config.documents.forgetTree(dir);
  }

  /// A replica's file under its namespace's own folder: one layout for every
  /// namespace kept on disk, `sync/<deviceId>/<namespace>/<file>`.
  String _replicaFile(AppConfig config, SettingAddress at, String file) =>
      p.join(config.syncDir, at.origin.deviceId!, namespace.name, file);

  static String _chatOf(SettingAddress at) =>
      at.chat ??
      (throw ArgumentError.value(
        at.chat,
        "chat",
        "a chat document needs its chat",
      ));
}
