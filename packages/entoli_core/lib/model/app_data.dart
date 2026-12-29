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

/// How a namespace's data crosses to another device.
enum DataReplication {
  /// As a settings document: its keys offered with the stamp each last
  /// changed at (`SyncDataOffer`), and a peer's write of one sent to the
  /// owner (`SyncDataWrite`). This is what [AppData] holds.
  document,

  /// On its own wire, by the feature the sync package binds to the
  /// namespace: a chat's log is the mirroring's (`SyncChatOpen`,
  /// `SyncRecordAppend`, ...). The store holds no document of it.
  log,
}

/// A kind of document the app keeps: the name it is filed and sent under, the
/// settings level it holds, and how its data is replicated.
enum DataNamespace {
  /// The app's settings, `settings.json`.
  settings(SettingScope.app),

  /// Each project's settings, `project.json`. A replica of another device's
  /// is filed at `sync/<deviceId>/projectSettings/<project>.json`.
  projectSettings(SettingScope.project),

  /// Each chat's settings, `meta.json`. A replica of another device's is held
  /// in memory, never filed: the chat's files are its home device's.
  chatMeta(SettingScope.chat),

  /// A chat's log, `conv.jsonl`: the one namespace that is not a document,
  /// replicated by the chat mirror over the arms of its own wire.
  chatLog(SettingScope.chat, replication: DataReplication.log);

  const DataNamespace(
    this.scope, {
    this.replication = DataReplication.document,
  });

  /// The settings level its documents hold.
  final SettingScope scope;

  /// How its data reaches another device; the store holds the documents only.
  final DataReplication replication;

  /// The namespaces the store holds, one per settings level: the only ones a
  /// peer's offer or write may name.
  static final documents = [
    for (final namespace in values)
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
/// A document is addressed by a [SettingAddress] — its origin, level, project
/// and chat. This device's files are the ones always written — `settings.json`,
/// `projects/<project>/project.json`, `<chat>/meta.json` — and a paired
/// device's replica is filed under `sync/<deviceId>/<namespace>/`, out of
/// every backup, except a chat's, which is held in memory alone.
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

  /// [at]'s document, loaded from its file the first time and again whenever
  /// the file has changed under it.
  SettingsDocument document(SettingAddress at) {
    final key = _key(at);
    final text = _text(at);
    final held = _documents[key];
    if (held != null && held.text == text) return held.doc;
    final doc = _load(at, text);
    _documents[key] = (doc: doc, text: text);
    return doc;
  }

  /// Whether [at]'s document is here: a file was written for it, or it is
  /// held now.
  bool has(SettingAddress at) {
    final key = _key(at);
    if (_documents.containsKey(key)) return true;
    return _text(at) != null;
  }

  /// What the file at [at]'s document holds, or null where there is none or
  /// the document lives in memory alone.
  String? _text(SettingAddress at) {
    final path = _path(at);
    return path == null ? null : config.documents.read(path);
  }

  /// Sets each of [values] in [at]'s document and persists it once, so a page
  /// saving many settings writes the file once and a write that fails leaves
  /// every one of them as they were.
  Future<void> writeAll(SettingAddress at, Map<Setting, Object?> values) =>
      _change(at, (doc) => doc.setAll(values));

  /// [change] on the document and its write as one turn, for a change that is
  /// not one setting's: the model windows a chat publishes.
  Future<void> update(
    SettingAddress at, {
    required void Function(SettingsDocument doc) change,
  }) => _change(at, change);

  /// [change] on the document and its write as one turn: a change made while
  /// another write to the same document is on its way lands after it, on the
  /// document the two share.
  Future<void> _change(
    SettingAddress at,
    void Function(SettingsDocument doc) change,
  ) {
    final key = _key(at);
    return _persisting.run(key, () async {
      final doc = document(at);
      final before = doc.copy();
      change(doc);
      // A change that made none is no write and no telling.
      if (doc.sameAs(before)) return;
      try {
        await _hold(key, _path(at), doc);
      } catch (_) {
        doc.restore(before);
        rethrow;
      }
      // Telling is not part of the write: a listener that throws leaves what
      // the file holds.
      _notify(key);
    });
  }

  /// Writes [at]'s document back to its file and tells its listeners: what
  /// the sync layer calls after merging an offer into a replica, or after
  /// replacing it.
  Future<void> persist(SettingAddress at) {
    final key = _key(at);
    return _persisting.run(key, () async {
      final doc = document(at);
      await _hold(key, _path(at), doc);
      _notify(key);
    });
  }

  /// Drops [at]'s document and its file, as deleting a chat does. A write
  /// already on its way lands first, so it cannot put the file back into a
  /// directory that is going.
  Future<void> remove(SettingAddress at) {
    final key = _key(at);
    return _persisting.run(key, () async {
      final path = _path(at);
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
  Future<void> settle() => _persisting.settle();

  /// Told when [at]'s document changes here. The returned function stops
  /// listening.
  void Function() watch(
    SettingAddress at, {
    required void Function() onChange,
  }) {
    final key = _key(at);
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
  /// replica files go and nothing of it is left to read, nor under the files'
  /// own cached texts.
  Future<void> forget(String deviceId) async {
    _documents.removeWhere((key, _) => key.deviceId == deviceId);
    _listeners.removeWhere((key, _) => key.deviceId == deviceId);
    _connected.remove(deviceId);
    final replica = config.fs.directory(p.join(config.syncDir, deviceId));
    if (replica.existsSync()) {
      try {
        await replica.delete(recursive: true);
      } catch (e) {
        logFailure("data", "the settings replica of $deviceId stayed", e);
      }
    }
    config.documents.forgetTree(p.join(config.syncDir, deviceId));
  }

  _DocumentKey _key(SettingAddress at) => (
    namespace: DataNamespace.of(at.scope).name,
    deviceId: at.origin.deviceId,
    project: at.project,
    chat: at.chat,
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

  /// Where [at]'s document is filed, or null where its replica is kept in
  /// memory alone.
  String? _path(SettingAddress at) {
    final origin = at.origin;
    if (!origin.isHere) _checkName(origin.deviceId!, "device id");
    if (at.project != null) _checkName(at.project!, "project");
    if (at.chat != null) _checkName(at.chat!, "chat");
    return switch (at.scope) {
      SettingScope.app =>
        origin.isHere ? config.settingsFile : _replicaFile(at, "settings.json"),
      SettingScope.project =>
        origin.isHere
            ? config.projectSettingsFile(project: at.project)
            : _replicaFile(at, "${at.project ?? defaultProjectDir}.json"),
      // A chat's settings replica is held in memory alone: the chat's files
      // are its home device's.
      SettingScope.chat =>
        origin.isHere
            ? config.metaFile(_chatOf(at), project: at.project)
            : null,
    };
  }

  static String _chatOf(SettingAddress at) =>
      at.chat ??
      (throw ArgumentError.value(
        at.chat,
        "chat",
        "a chat document needs its chat",
      ));

  /// A replica's file under its namespace's own folder: one layout for every
  /// namespace kept on disk, `sync/<deviceId>/<namespace>/<file>`.
  String _replicaFile(SettingAddress at, String file) => p.join(
    config.syncDir,
    at.origin.deviceId!,
    DataNamespace.of(at.scope).name,
    file,
  );

  SettingsDocument _load(SettingAddress at, String? text) {
    final namespace = DataNamespace.of(at.scope);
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
      by: at.origin.isHere ? deviceId : null,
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
