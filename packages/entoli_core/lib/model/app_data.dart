import "dart:convert";

import "package:path/path.dart" as p;

import "config.dart";
import "log.dart";
import "project.dart" show defaultProjectDir;
import "settings/address.dart";
import "settings/origin.dart";
import "settings/setting.dart";

/// A kind of document the store holds: the name it is known by and how its
/// values travel to another device.
final class DataNamespace {
  const DataNamespace(
    this.name, {
    this.replicator = const SnapshotReplicator(),
  });

  final String name;
  final DataReplicator replicator;

  @override
  bool operator ==(Object other) =>
      other is DataNamespace && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => "DataNamespace($name)";
}

/// How a namespace's documents cross to another device: the sync layer
/// settles an offer with the one its namespace declares.
abstract class DataReplicator {
  const DataReplicator();
}

/// A document sent whole: every synced key, with the stamp it last changed
/// at.
final class SnapshotReplicator extends DataReplicator {
  const SnapshotReplicator();
}

/// The namespaces every device holds.
abstract final class DataNamespaces {
  /// The app's settings, `settings.json`.
  static const settings = DataNamespace("settings");

  /// Each project's settings, `project.json`.
  static const projectSettings = DataNamespace("projectSettings");

  /// Each chat's settings, `meta.json`.
  static const chatMeta = DataNamespace("chatMeta");

  static DataNamespace of(SettingScope scope) => switch (scope) {
    SettingScope.app => settings,
    SettingScope.project => projectSettings,
    SettingScope.chat => chatMeta,
  };
}

/// Writes a value to the device whose document [at] names; the sync hub
/// binds it. [value] is the wire value the setting encoded. Answers null when
/// the owner applied it, or the reason it did not.
abstract interface class RemoteWriter {
  Future<String?> writeRemote(SettingAddress at, String key, Object? value);
}

/// The store every settings document is read and written through: this
/// device's, and the replica it keeps of each paired device's.
///
/// A document is addressed by its origin, namespace, project and chat. This
/// device's files are the ones always written — `settings.json`,
/// `projects/<project>/project.json`, `<chat>/meta.json` — and a paired
/// device's replica lives under `sync/<deviceId>/`, out of every backup.
///
/// A document is read through [SettingsDocument]s and kept, keyed by the text
/// it was read from, so a write made through [AppConfig.documents] (a
/// notifier's save, a restore) is picked up the next time it is asked for.
/// A write here persists at once and tells the address's listeners.
/// Reading and writing files is through [AppConfig.documents] and synchronous
/// where it can be; only persisting a write is a future.
class AppData {
  AppData(this.config, {this.deviceId, this.remoteWriter});

  final AppConfig config;

  /// This device's id, stamped on each change made here; null before the
  /// sync identity is known.
  String? deviceId;

  /// Where a write to a paired device's document is sent; null while no hub
  /// is bound.
  RemoteWriter? remoteWriter;

  final Map<_DocumentKey, _Held> _documents = {};
  final Map<_DocumentKey, List<void Function()>> _listeners = {};
  final Set<String> _connected = {};

  /// Marks [deviceId]'s documents as reachable: what is in the replica is
  /// what that device says now.
  void connect(String deviceId) => _connected.add(deviceId);

  /// Marks [deviceId] as away: a query for one of its settings answers by the
  /// setting's `away` policy.
  void disconnect(String deviceId) => _connected.remove(deviceId);

  /// Whether [origin]'s device is reachable; this device always is.
  bool isConnected(SettingsOrigin origin) =>
      origin.isHere || _connected.contains(origin.deviceId);

  /// [origin]'s [namespace] document at [project]/[chat], loaded from its
  /// file the first time and again whenever the file has changed under it.
  SettingsDocument document(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final key = _key(origin, namespace, project, chat);
    final path = _path(origin, namespace, project, chat);
    final text = config.documents.read(path);
    final held = _documents[key];
    if (held != null && held.text == text) return held.doc;
    final doc = _load(origin, namespace, path, text);
    _documents[key] = (doc: doc, text: text);
    return doc;
  }

  /// Sets [setting] to [value] in [origin]'s [namespace] document, persists
  /// it and tells the address's listeners.
  Future<void> write<T extends Object>(
    SettingsOrigin origin,
    DataNamespace namespace,
    Setting<T> setting,
    T? value, {
    String? project,
    String? chat,
  }) async {
    final doc = document(origin, namespace, project: project, chat: chat);
    doc.set(setting, value);
    await persist(origin, namespace, project: project, chat: chat);
  }

  /// Writes the held document at [origin]'s address back to its file and
  /// tells its listeners: what the sync layer calls after merging an offer
  /// into a replica, or after replacing it.
  Future<void> persist(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) async {
    final key = _key(origin, namespace, project, chat);
    final doc = document(origin, namespace, project: project, chat: chat);
    final path = _path(origin, namespace, project, chat);
    final text = jsonEncode(doc.toJson());
    _documents[key] = (doc: doc, text: text);
    final dir = config.fs.directory(p.dirname(path));
    if (!dir.existsSync()) await dir.create(recursive: true);
    await config.documents.write(path, text);
    _notify(key);
  }

  /// Replaces [origin]'s replica of [namespace] at [project]/[chat] with
  /// [json], as the device sent it.
  Future<void> putReplica(
    SettingsOrigin origin,
    DataNamespace namespace,
    Map<String, Object?> json, {
    String? project,
    String? chat,
  }) async {
    final key = _key(origin, namespace, project, chat);
    final path = _path(origin, namespace, project, chat);
    final text = jsonEncode(json);
    final doc = SettingsDocument(
      json: json,
      root: namespace.name == DataNamespaces.settings.name,
      tracking: true,
    );
    _documents[key] = (doc: doc, text: text);
    final dir = config.fs.directory(p.dirname(path));
    if (!dir.existsSync()) await dir.create(recursive: true);
    await config.documents.write(path, text);
    _notify(key);
  }

  /// Told when [origin]'s [namespace] document at [project]/[chat] changes
  /// here. The returned function stops listening.
  void Function() watch(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
    required void Function() onChange,
  }) {
    final key = _key(origin, namespace, project, chat);
    final list = _listeners.putIfAbsent(key, () => [])..add(onChange);
    return () {
      list.remove(onChange);
      if (list.isEmpty) _listeners.remove(key);
    };
  }

  _DocumentKey _key(
    SettingsOrigin origin,
    DataNamespace namespace,
    String? project,
    String? chat,
  ) => (
    namespace: namespace.name,
    deviceId: origin.deviceId,
    project: project,
    chat: chat,
  );

  String _path(
    SettingsOrigin origin,
    DataNamespace namespace,
    String? project,
    String? chat,
  ) {
    final name = namespace.name;
    if (origin.isHere) {
      if (name == DataNamespaces.settings.name) return config.settingsFile;
      if (name == DataNamespaces.projectSettings.name) {
        return config.projectSettingsFile(project: project);
      }
      if (name == DataNamespaces.chatMeta.name) {
        if (chat == null) {
          throw ArgumentError.value(
            chat,
            "chat",
            "a chat document needs its chat",
          );
        }
        return config.metaFile(chat, project: project);
      }
    } else {
      final base = p.join(config.syncDir, origin.deviceId!);
      if (name == DataNamespaces.settings.name) {
        return p.join(base, "settings.json");
      }
      if (name == DataNamespaces.projectSettings.name) {
        return p.join(
          base,
          "projects",
          project ?? defaultProjectDir,
          "project.json",
        );
      }
      if (name == DataNamespaces.chatMeta.name) {
        if (chat == null) {
          throw ArgumentError.value(
            chat,
            "chat",
            "a chat document needs its chat",
          );
        }
        return p.join(
          base,
          "chats",
          project ?? defaultProjectDir,
          chat,
          "meta.json",
        );
      }
    }
    throw ArgumentError.value(namespace, "namespace", "no file for it");
  }

  SettingsDocument _load(
    SettingsOrigin origin,
    DataNamespace namespace,
    String path,
    String? text,
  ) {
    Map<String, Object?>? json;
    if (text != null) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) json = Map<String, Object?>.from(decoded);
      } catch (e) {
        logFailure("data", "a ${namespace.name} document did not parse", e);
      }
    }
    return SettingsDocument(
      json: json,
      root: namespace.name == DataNamespaces.settings.name,
      tracking: true,
      by: origin.isHere ? deviceId : null,
    );
  }

  void _notify(_DocumentKey key) {
    for (final listener in [...?_listeners[key]]) {
      listener();
    }
  }
}

typedef _DocumentKey = ({
  String namespace,
  String? deviceId,
  String? project,
  String? chat,
});

typedef _Held = ({SettingsDocument doc, String? text});
