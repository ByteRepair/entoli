import "package:path/path.dart" as p;

import "chat_log.dart" show ChatRecord;
import "chat_log_node.dart";
import "config.dart";
import "data_node.dart";
import "keyed_queue.dart";
import "log.dart";
import "settings/address.dart";
import "settings/document_node.dart";
import "settings/origin.dart";
import "settings/setting.dart";
import "sync/data_merge.dart" show WireFields;

/// Writes to the device whose document [at] names; the sync hub binds it.
/// [fields] is what a settings page changed, each key's new wire value under
/// `v` and the stamp it was read at under `at`/`by`, the whole group landing
/// or none of it. Answers null when the owner applied every key, or the
/// reason it did not.
abstract interface class RemoteWriter {
  Future<String?> writeRemote(SettingAddress at, WireFields fields);
}

/// The store every settings document and chat log is read and written through:
/// this device's, and the copy it keeps of each paired device's.
///
/// An address names an origin, a level, a project and a chat. Each namespace
/// keeps its data in the data directory — `settings.json`,
/// `projects/<project>/project.json`, `<chat>/meta.json`, `conv.jsonl` — and a
/// paired device's replica is filed under `sync/<deviceId>/<namespace>/`, out
/// of every backup, except a chat's, which is held in memory alone.
///
/// The store keeps the address space, the lifetime of what is read and the
/// order writes land in; a [DataNode] owns the format, the file and the
/// retention of its namespace. A document is kept, keyed by the text it was
/// read from, so a write made through [AppConfig.documents] (a notifier's
/// save, a restore) is picked up the next time it is asked for. A write here
/// persists at once and tells the address's listeners. A log is not kept: it
/// is read and written as its file holds it.
class AppData {
  AppData(this.config, {String? deviceId, this.remoteWriter}) {
    this.deviceId = deviceId;
  }

  final AppConfig config;

  final Map<DataNamespace, DocumentNode> _documentNodes = {
    for (final namespace in DataNamespace.documents)
      namespace: DocumentNode(namespace),
  };
  final ChatLogNode _log = const ChatLogNode();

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

  final Map<_DataKey, _Held> _documents = {};
  final Map<_DataKey, List<void Function()>> _listeners = {};

  /// One write at a time per address: a second write lands after the first,
  /// with what the document holds by then, never with the text read before
  /// the first had gone.
  final _persisting = KeyedQueue();
  final Set<String> _connected = {};

  DataHost get _host => (config: config, deviceId: _deviceId);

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
    final node = _documentNode(at);
    final key = _key(node, at);
    final text = node.text(_host, at);
    final held = _documents[key];
    if (held != null && held.text == text) return held.doc;
    final doc = node.decode(_host, text, at);
    _documents[key] = (doc: doc, text: text);
    return doc;
  }

  /// Whether [at]'s document is here: a file was written for it, or it is
  /// held now.
  bool has(SettingAddress at) {
    final node = _documentNode(at);
    final key = _key(node, at);
    if (_documents.containsKey(key)) return true;
    return node.text(_host, at) != null;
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
    final node = _documentNode(at);
    final key = _key(node, at);
    return _persisting.run(key, () async {
      final doc = document(at);
      final before = doc.copy();
      change(doc);
      // A change that made none is no write and no telling.
      if (doc.sameAs(before)) return;
      try {
        await _hold(node, key, at, doc);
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
    final node = _documentNode(at);
    final key = _key(node, at);
    return _persisting.run(key, () async {
      final doc = document(at);
      await _hold(node, key, at, doc);
      _notify(key);
    });
  }

  /// Drops [at]'s document and its file, as deleting a chat does. A write
  /// already on its way lands first, so it cannot put the file back into a
  /// directory that is going.
  Future<void> remove(SettingAddress at) {
    final node = _documentNode(at);
    final key = _key(node, at);
    return _persisting.run(key, () async {
      _documents.remove(key);
      await node.remove(_host, at);
      _notify(key);
    });
  }

  /// Holds [doc] as the one at [at] holds what it writes; a document kept in
  /// memory alone has no file and is never written.
  Future<void> _hold(
    DocumentNode node,
    _DataKey key,
    SettingAddress at,
    SettingsDocument doc,
  ) async {
    final previous = _documents[key];
    if (node.retention(at) == DataRetention.memory) {
      _documents[key] = (doc: doc, text: null);
      return;
    }
    final text = node.encode(doc, at);
    // Held against the document as its write starts, the moment the cached
    // text changes with it: a reader in between must not load a second
    // document for the key, whose changes this one's would then overwrite.
    _documents[key] = (doc: doc, text: text);
    try {
      await node.write(_host, at, text);
    } catch (_) {
      // A write that failed is not what the file holds.
      previous != null ? _documents[key] = previous : _documents.remove(key);
      rethrow;
    }
  }

  /// [at]'s log, read from its file as it is now.
  Future<List<ChatRecord>> log(SettingAddress at) => _log.read(_host, at);

  /// Add [records] to the end of [at]'s log: the one way a conversation is
  /// written, so a turn killed halfway keeps what it had already written.
  Future<void> appendLog(SettingAddress at, List<ChatRecord> records) =>
      _logTurn(at, () => _log.append(_host, at, records));

  /// Write [at]'s log anew, in place of what it held: a kept copy made what
  /// its home device says it is.
  Future<void> rewriteLog(SettingAddress at, List<ChatRecord> records) =>
      _logTurn(at, () => _log.replace(_host, at, records));

  /// Drops [at]'s log and its file, as deleting a chat does. A write already
  /// on its way lands first.
  Future<void> removeLog(SettingAddress at) =>
      _logTurn(at, () => _log.remove(_host, at));

  /// A log's write in its turn on the address: a read in between is the
  /// file's, and no reader waits. A log has no listeners: its records reach
  /// another device over the chat mirror's own wire.
  Future<void> _logTurn(SettingAddress at, Future<void> Function() write) =>
      _persisting.run(_key(_log, at), write);

  /// Waits for every write started here to land: a closing hub calls it so
  /// none outlives the files it wrote to.
  Future<void> settle() => _persisting.settle();

  /// Told when [at]'s document changes here. The returned function stops
  /// listening.
  void Function() watch(
    SettingAddress at, {
    required void Function() onChange,
  }) {
    final key = _key(_documentNode(at), at);
    final list = _listeners.putIfAbsent(key, () => [])..add(onChange);
    return () {
      // Called twice, or after the device's copies went: only the list this
      // listener joined is the one to prune, never a newer one for the key.
      if (!identical(_listeners[key], list)) return;
      list.remove(onChange);
      if (list.isEmpty) _listeners.remove(key);
    };
  }

  /// Drops what is held of [deviceId]'s data, as unpairing does: its replica
  /// files go and nothing of it is left to read, nor under the files' own
  /// cached texts.
  Future<void> forget(String deviceId) async {
    _documents.removeWhere((key, _) => key.deviceId == deviceId);
    _listeners.removeWhere((key, _) => key.deviceId == deviceId);
    _connected.remove(deviceId);
    for (final DataNode<Object?> node in [..._documentNodes.values, _log]) {
      await node.forget(_host, deviceId);
    }
    // Each node has taken its own; the folder that held them is the store's,
    // and what it still holds is nothing to keep. Whatever was cached under it
    // goes with it, so nothing of the device answers from a path it left.
    final folder = p.join(config.syncDir, deviceId);
    config.documents.forgetTree(folder);
    try {
      final replica = config.fs.directory(folder);
      if (replica.existsSync()) await replica.delete(recursive: true);
    } catch (e) {
      logFailure("data", "the replica folder of $deviceId stayed", e);
    }
  }

  DocumentNode _documentNode(SettingAddress at) =>
      _documentNodes[DataNamespace.of(at.scope)]!;

  _DataKey _key(DataNode<Object?> node, SettingAddress at) => (
    namespace: node.namespace,
    deviceId: at.origin.deviceId,
    project: at.project,
    chat: at.chat,
  );

  /// Whether [at] names one document the store holds: a peer sends the
  /// address it names, so each of its names must be one a file may be filed
  /// under, and the level must be the one they say.
  static bool holds(SettingAddress at) {
    if (!at.origin.isHere && !isDataName(at.origin.deviceId ?? "")) {
      return false;
    }
    if (at.project case final project? when !isDataName(project)) {
      return false;
    }
    if (at.chat case final chat? when !isDataName(chat)) return false;
    return switch (at.scope) {
      SettingScope.app => at.project == null && at.chat == null,
      SettingScope.project => at.chat == null,
      SettingScope.chat => at.chat != null,
    };
  }

  void _notify(_DataKey key) {
    final list = _listeners[key];
    if (list == null) return;
    for (final listener in [...list]) {
      listener();
    }
  }
}

typedef _DataKey = ({
  DataNamespace namespace,
  String? deviceId,
  String? project,
  String? chat,
});

typedef _Held = ({SettingsDocument doc, String? text});
