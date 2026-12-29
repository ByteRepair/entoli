import "dart:convert";

import "package:path/path.dart" as p;

import "config.dart";
import "keyed_queue.dart";
import "log.dart";
import "project.dart" show defaultProjectDir;
import "settings/address.dart";
import "settings/origin.dart";
import "settings/setting.dart";
import "sync/data_merge.dart" show WireFields;

/// Where the replica kept of a paired device's document lives.
enum ReplicaStorage {
  /// A file under `sync/<deviceId>/<namespace>/`, out of every backup.
  disk,

  /// Memory alone, never filed: a chat's settings are its home device's, and
  /// its files are not here to be backed up.
  memory,
}

/// How a namespace's data crosses to another device.
enum DataReplication {
  /// As a settings document: its keys offered with the stamp each last
  /// changed at (`SyncDataOffer`), and a peer's write of one sent to the
  /// owner (`SyncDataWrite`). This is what [AppData] holds.
  document,

  /// On its own wire, by the replicator the sync package binds to the
  /// namespace: a chat's log is the mirroring's (`SyncChatOpen`,
  /// `SyncRecordAppend`, ...). The store holds no document of it.
  log,
}

/// A kind of document the store holds: the name it is known by, the settings
/// level it holds, how its data is replicated and where a replica of it is
/// kept.
final class DataNamespace {
  const DataNamespace(
    this.name, {
    required this.scope,
    this.replication = DataReplication.document,
    this.replica = ReplicaStorage.disk,
  });

  final String name;

  /// The settings level its documents hold.
  final SettingScope scope;

  /// How its data reaches another device; the store holds the documents only.
  final DataReplication replication;

  /// Where a paired device's copy of this namespace is kept here.
  final ReplicaStorage replica;

  @override
  bool operator ==(Object other) =>
      other is DataNamespace && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => "DataNamespace($name)";
}

/// The namespaces every device holds.
abstract final class DataNamespaces {
  /// The app's settings, `settings.json`.
  static const settings = DataNamespace("settings", scope: SettingScope.app);

  /// Each project's settings, `project.json`. A replica of another device's
  /// is filed at `sync/<deviceId>/projectSettings/<project>.json`.
  static const projectSettings = DataNamespace(
    "projectSettings",
    scope: SettingScope.project,
  );

  /// Each chat's settings, `meta.json`. A replica of another device's is held
  /// in memory, as a mirrored chat's was: the chat's files are its home's.
  static const chatMeta = DataNamespace(
    "chatMeta",
    scope: SettingScope.chat,
    replica: ReplicaStorage.memory,
  );

  /// A chat's log, `conv.jsonl`: the one namespace that is not a document,
  /// replicated by the chat mirror over the arms of its own wire.
  static const chatLog = DataNamespace(
    "chatLog",
    scope: SettingScope.chat,
    replication: DataReplication.log,
    replica: ReplicaStorage.memory,
  );

  /// Every namespace: each kind of data the app keeps is one of them.
  static const all = [settings, projectSettings, chatMeta, chatLog];

  /// The namespaces the store holds, one per settings level: the only ones a
  /// peer's offer or write may name.
  static final documents = [
    for (final namespace in all)
      if (namespace.replication == DataReplication.document) namespace,
  ];

  /// The document namespace that holds [scope]'s settings.
  static DataNamespace of(SettingScope scope) => switch (scope) {
    SettingScope.app => settings,
    SettingScope.project => projectSettings,
    SettingScope.chat => chatMeta,
  };

  /// The document namespace a peer named, or null where the name is none this
  /// build writes a document for.
  static DataNamespace? named(String name) {
    for (final namespace in documents) {
      if (namespace.name == name) return namespace;
    }
    return null;
  }
}

/// Writes to the device whose document [at] names; the sync hub binds it.
/// [fields] is what a settings page changed, each key's new wire value under
/// `v` and the stamp it was read at under `at`/`by`, the whole group landing
/// or none of it. Answers null when the owner applied every key, or the
/// reason it did not.
abstract interface class RemoteWriter {
  Future<String?> writeRemote(SettingAddress at, WireFields fields);
}

/// The store every settings document is read and written through: this
/// device's, and the replica it keeps of each paired device's.
///
/// A document is addressed by its origin, namespace, project and chat. This
/// device's files are the ones always written — `settings.json`,
/// `projects/<project>/project.json`, `<chat>/meta.json` — and a paired
/// device's replica is filed under `sync/<deviceId>/<namespace>/`, out of
/// every backup, for the namespaces that declare [ReplicaStorage.disk]; a
/// chat's settings replica is held in memory alone.
///
/// A document is read through [SettingsDocument]s and kept, keyed by the text
/// it was read from, so a write made through [AppConfig.documents] (a
/// notifier's save, a restore) is picked up the next time it is asked for.
/// A write here persists at once and tells the address's listeners.
/// Reading and writing files is through [AppConfig.documents] and synchronous
/// where it can be; only persisting a write is a future.
class AppData {
  AppData(this.config, {String? deviceId, this.remoteWriter}) {
    this.deviceId = deviceId;
  }

  final AppConfig config;

  /// This device's id, stamped on each change made here; null before the
  /// sync identity is known.
  String? get deviceId => _deviceId;

  set deviceId(String? value) {
    if (value == _deviceId) return;
    _deviceId = value;
    if (value == null) return;
    // Documents read before the id was known stamp changes with none: they are
    // read again, so what is changed from now on says which device changed it.
    _documents.removeWhere(
      (key, held) => key.deviceId == null && held.doc.by == null,
    );
  }

  String? _deviceId;

  /// Where a write to a paired device's document is sent; null while no hub
  /// is bound.
  RemoteWriter? remoteWriter;

  final Map<_DocumentKey, _Held> _documents = {};
  final Map<_DocumentKey, List<void Function()>> _listeners = {};

  /// One write at a time per document: a second write lands after the first,
  /// with what the document holds by then, never with the text read before
  /// the first had gone.
  final _persisting = KeyedQueue();
  final Set<String> _connected = {};

  /// Marks [deviceId]'s documents as reachable: what is in the replica is
  /// what that device says now.
  void connect(String deviceId) => _reach(deviceId, reachable: true);

  /// Marks [deviceId] as away: a query for one of its settings answers by the
  /// setting's `away` policy.
  void disconnect(String deviceId) => _reach(deviceId, reachable: false);

  /// Whether [origin]'s device is reachable; this device always is.
  bool isConnected(SettingsOrigin origin) =>
      origin.isHere || _connected.contains(origin.deviceId);

  /// A device coming or going changes what every document kept of it answers
  /// (the `away` policy), though none of them was written: its readers are
  /// told.
  void _reach(String deviceId, {required bool reachable}) {
    final changed = reachable
        ? _connected.add(deviceId)
        : _connected.remove(deviceId);
    if (!changed) return;
    for (final key in [..._listeners.keys]) {
      if (key.deviceId == deviceId) _notify(key);
    }
  }

  /// [origin]'s [namespace] document at [project]/[chat], loaded from its
  /// file the first time and again whenever the file has changed under it.
  SettingsDocument document(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final key = _key(origin, namespace, project, chat);
    final text = _text(origin, namespace, project, chat);
    final held = _documents[key];
    if (held != null && held.text == text) return held.doc;
    final doc = _load(origin, namespace, text);
    _documents[key] = (doc: doc, text: text);
    return doc;
  }

  /// Whether [origin]'s [namespace] document at [project]/[chat] is here: a
  /// file was written for it, or it is held now.
  bool has(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final key = _key(origin, namespace, project, chat);
    if (_documents.containsKey(key)) return true;
    return _text(origin, namespace, project, chat) != null;
  }

  /// What the file at [origin]'s [namespace] document holds, or null where
  /// there is none or the document lives in memory alone.
  String? _text(
    SettingsOrigin origin,
    DataNamespace namespace,
    String? project,
    String? chat,
  ) {
    final path = _path(origin, namespace, project, chat);
    return path == null ? null : config.documents.read(path);
  }

  /// Sets [setting] to [value] in [origin]'s [namespace] document, persists
  /// it and tells the address's listeners. A write that does not land leaves
  /// the document as it was: a page told the save failed reads the old value.
  Future<void> write<T extends Object>(
    SettingsOrigin origin,
    DataNamespace namespace,
    Setting<T> setting,
    T? value, {
    String? project,
    String? chat,
  }) => writeAll(
    origin,
    namespace,
    {setting: value},
    project: project,
    chat: chat,
  );

  /// Sets each of [values] in [origin]'s [namespace] document and persists it
  /// once, so a page saving many settings writes the file once and a write
  /// that fails leaves every one of them as they were.
  Future<void> writeAll(
    SettingsOrigin origin,
    DataNamespace namespace,
    Map<Setting, Object?> values, {
    String? project,
    String? chat,
  }) => _change(
    origin,
    namespace,
    project: project,
    chat: chat,
    change: (doc) => doc.setAll(values),
  );

  /// [change] on the document and its write as one turn, for a change that is
  /// not one setting's: the model windows a chat publishes.
  Future<void> update(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
    required void Function(SettingsDocument doc) change,
  }) =>
      _change(origin, namespace, project: project, chat: chat, change: change);

  /// [change] on the document and its write as one turn: a change made while
  /// another write to the same document is on its way lands after it, on the
  /// document the two share.
  Future<void> _change(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
    required void Function(SettingsDocument doc) change,
  }) {
    final key = _key(origin, namespace, project, chat);
    return _persisting.run(_queueKey(key), () async {
      final doc = document(origin, namespace, project: project, chat: chat);
      final before = doc.copy();
      change(doc);
      // A change that made none is no write and no telling.
      if (doc.sameAs(before)) return;
      try {
        await _hold(key, _path(origin, namespace, project, chat), doc);
      } catch (_) {
        doc.restore(before);
        rethrow;
      }
      // Telling is not part of the write: a listener that throws leaves what
      // the file holds.
      _notify(key);
    });
  }

  /// Writes the held document at [origin]'s address back to its file and
  /// tells its listeners: what the sync layer calls after merging an offer
  /// into a replica, or after replacing it.
  Future<void> persist(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final key = _key(origin, namespace, project, chat);
    return _persisting.run(_queueKey(key), () async {
      final doc = document(origin, namespace, project: project, chat: chat);
      await _hold(key, _path(origin, namespace, project, chat), doc);
      _notify(key);
    });
  }

  /// Drops [origin]'s [namespace] document at [project]/[chat] and its file,
  /// as deleting a chat does. A write already on its way lands first, so it
  /// cannot put the file back into a directory that is going.
  Future<void> remove(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final key = _key(origin, namespace, project, chat);
    return _persisting.run(_queueKey(key), () async {
      final path = _path(origin, namespace, project, chat);
      _documents.remove(key);
      if (path != null) {
        config.documents.forget(path);
        final file = config.fs.file(path);
        if (file.existsSync()) await file.delete();
      }
      _notify(key);
    });
  }

  /// Holds [doc] as the one at [path] holds what it writes; a document kept
  /// in memory alone has no [path] and is never filed.
  Future<void> _hold(
    _DocumentKey key,
    String? path,
    SettingsDocument doc,
  ) async {
    final previous = _documents[key];
    if (path == null) {
      _documents[key] = (doc: doc, text: null);
      return;
    }
    final dir = config.fs.directory(p.dirname(path));
    if (!dir.existsSync()) await dir.create(recursive: true);
    final text = jsonEncode(doc.toJson());
    // Held against the document as its write starts, the moment the cached
    // text changes with it: a reader in between must not load a second
    // document for the key, whose changes this one's would then overwrite.
    _documents[key] = (doc: doc, text: text);
    try {
      await config.documents.write(path, text);
    } catch (_) {
      // A write that failed is not what the file holds.
      previous != null ? _documents[key] = previous : _documents.remove(key);
      rethrow;
    }
  }

  /// Waits for every write started here to land: a closing hub calls it so
  /// none outlives the files it wrote to.
  Future<void> settle() async {
    do {
      await _persisting.done;
    } while (_persisting.length > 0);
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
      // Called twice, or after the device's copies went: only the list this
      // listener joined is the one to prune, never a newer one for the key.
      if (!identical(_listeners[key], list)) return;
      list.remove(onChange);
      if (list.isEmpty) _listeners.remove(key);
    };
  }

  /// Drops what is held of [deviceId]'s documents, as unpairing does: its
  /// replica files are gone and nothing of it is left to read, nor under the
  /// files' own cached texts.
  void forget(String deviceId) {
    _documents.removeWhere((key, _) => key.deviceId == deviceId);
    _listeners.removeWhere((key, _) => key.deviceId == deviceId);
    _connected.remove(deviceId);
    config.documents.forgetTree(p.join(config.syncDir, deviceId));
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

  /// Whether [name] is one path segment a document may be filed under, as a
  /// device, project or chat names it: a peer's offer names all three, and
  /// none of them may lead out of the directory it is written in.
  static bool isDocumentName(String name) =>
      name.isNotEmpty &&
      name != "." &&
      name != ".." &&
      !name.contains("/") &&
      !name.contains("\\") &&
      !name.contains("\u0000");

  static void _checkName(String value, String what) {
    if (!isDocumentName(value)) {
      throw ArgumentError.value(value, what, "not a document name");
    }
  }

  /// Where [origin]'s [namespace] document at [project]/[chat] is filed, or
  /// null where its replica is kept in memory alone.
  String? _path(
    SettingsOrigin origin,
    DataNamespace namespace,
    String? project,
    String? chat,
  ) {
    if (namespace.replication != DataReplication.document) {
      throw ArgumentError.value(namespace, "namespace", "not a document");
    }
    if (!origin.isHere) _checkName(origin.deviceId!, "device id");
    if (project != null) _checkName(project, "project");
    if (chat != null) _checkName(chat, "chat");
    if (!origin.isHere && namespace.replica == ReplicaStorage.memory) {
      return null;
    }
    if (namespace == DataNamespaces.settings) {
      return origin.isHere
          ? config.settingsFile
          : _replicaFile(origin, namespace, "settings.json");
    }
    if (namespace == DataNamespaces.projectSettings) {
      return origin.isHere
          ? config.projectSettingsFile(project: project)
          : _replicaFile(
              origin,
              namespace,
              "${project ?? defaultProjectDir}.json",
            );
    }
    if (namespace == DataNamespaces.chatMeta) {
      final id =
          chat ??
          (throw ArgumentError.value(
            chat,
            "chat",
            "a chat document needs its chat",
          ));
      if (origin.isHere) return config.metaFile(id, project: project);
      return _replicaFile(
        origin,
        namespace,
        p.join(project ?? defaultProjectDir, "$id.json"),
      );
    }
    throw ArgumentError.value(namespace, "namespace", "no file for it");
  }

  /// A replica's file under its namespace's own folder: one layout for every
  /// namespace kept on disk, `sync/<deviceId>/<namespace>/<file>`.
  String _replicaFile(
    SettingsOrigin origin,
    DataNamespace namespace,
    String file,
  ) => p.join(config.syncDir, origin.deviceId!, namespace.name, file);

  SettingsDocument _load(
    SettingsOrigin origin,
    DataNamespace namespace,
    String? text,
  ) {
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
      root: namespace.name == DataNamespaces.settings.name,
      tracking: true,
      by: origin.isHere ? deviceId : null,
    );
  }

  static String _queueKey(_DocumentKey key) =>
      "${key.namespace}|${key.deviceId}|${key.project}|${key.chat}";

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
