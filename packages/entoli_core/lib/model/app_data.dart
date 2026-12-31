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

/// A kind of document the store keeps: the name it is filed and sent under,
/// and the settings level it holds. Only these may a peer's offer or write
/// name.
enum DataNamespace {
  settings(SettingScope.app),

  projectSettings(SettingScope.project),

  chatMeta(SettingScope.chat);

  const DataNamespace(this.scope);

  final SettingScope scope;

  static DataNamespace of(SettingScope scope) => switch (scope) {
    SettingScope.app => settings,
    SettingScope.project => projectSettings,
    SettingScope.chat => chatMeta,
  };

  static DataNamespace? named(String name) => values.asNameMap()[name];
}

/// Whether [name] is one path segment data may be filed under, as a device,
/// project or chat names it: a peer's offer names all three, and none of them
/// may lead out of the directory it is written in.
bool _isDataName(String name) =>
    name.isNotEmpty &&
    name != "." &&
    name != ".." &&
    !name.contains("/") &&
    !name.contains("\\") &&
    !name.contains("\u0000");

void _checkDataName(String value, String what) {
  if (!_isDataName(value)) {
    throw ArgumentError.value(value, what, "not a data name");
  }
}

/// Writes to the device whose document [at] names; the sync hub binds it.
/// [fields] is what a settings page changed, each key's new wire value under
/// `v` and the stamp it was read at under `at`/`by`, the whole group landing
/// or none of it. Answers null when the owner applied every key, or the
/// reason it did not.
abstract interface class RemoteWriter {
  Future<String?> writeRemote(SettingAddress at, WireFields fields);

  /// [deviceId] as a refusal the user reads names it: by name and id.
  String named(String deviceId);
}

/// The store every settings document is read and written through: this
/// device's, and the copy it keeps of each paired device's.
/// A paired device's chat replica is held in memory alone: a chat's files are
/// its home device's.
class AppData {
  AppData(this.config, {this._deviceId, this.remoteWriter});

  final AppConfig config;

  String? get deviceId => _deviceId;

  set deviceId(String? value) {
    if (value == _deviceId) return;
    _deviceId = value;
    if (value == null) return;
    // Documents read before the id was known stamp changes with none: they are
    // read again, so what is changed from now on says which device changed it.
    _documents.removeWhere(
      (at, held) => at.origin.isHere && held.doc.by == null,
    );
  }

  String? _deviceId;

  RemoteWriter? remoteWriter;

  final Map<SettingAddress, _Held> _documents = {};
  final Map<SettingAddress, List<void Function()>> _listeners = {};

  /// One write at a time per address: a second write lands after the first,
  /// with what the document holds by then, never with the text read before
  /// the first had gone.
  final _persisting = KeyedQueue();
  final Set<String> _connected = {};

  void connect(String deviceId) => _reach(deviceId, reachable: true);

  /// Marks [deviceId] as away: a query for one of its settings answers by the
  /// setting's `away` policy.
  void disconnect(String deviceId) => _reach(deviceId, reachable: false);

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
    for (final at in [..._listeners.keys]) {
      if (at.origin.deviceId == deviceId) _notify(at);
    }
  }

  /// [at]'s document, loaded from its file the first time and again whenever
  /// the file has changed under it.
  SettingsDocument document(SettingAddress at) {
    final text = _inMemory(at) ? null : config.documents.read(_path(at));
    final held = _documents[at];
    if (held != null && held.text == text) return held.doc;
    final doc = SettingsDocument(
      json: _parse(text, DataNamespace.of(at.scope)),
      root: at.scope == SettingScope.app,
      tracking: true,
      // A replica is another device's: a change made to it here is nobody's.
      by: at.origin.isHere ? _deviceId : null,
    );
    _documents[at] = (doc: doc, text: text);
    return doc;
  }

  /// [change] on [at]'s document and its write as one turn: a change made
  /// while another write to the same document is on its way lands after it,
  /// on the document the two share. A write that fails leaves the document as
  /// it was.
  Future<void> update(
    SettingAddress at, {
    required void Function(SettingsDocument doc) change,
  }) => _persisting.run(at, () async {
    final doc = document(at);
    final before = doc.copy();
    change(doc);
    // A change that made none is no write and no telling.
    if (doc.sameAs(before)) return;
    try {
      await _hold(at, doc);
    } catch (_) {
      doc.restore(before);
      rethrow;
    }
    _notify(at);
  });

  /// Drops [at]'s document and its file, as deleting a chat does. A write
  /// already on its way lands first, so it cannot put the file back into a
  /// directory that is going.
  Future<void> remove(SettingAddress at) => _persisting.run(at, () async {
    _documents.remove(at);
    if (!_inMemory(at)) {
      final path = _path(at);
      config.documents.forget(path);
      final file = config.fs.file(path);
      if (file.existsSync()) await file.delete();
    }
    _notify(at);
  });

  /// Writes [doc], which [document] has just held for [at], to its file.
  Future<void> _hold(SettingAddress at, SettingsDocument doc) async {
    if (_inMemory(at)) return;
    final previous = _documents[at]!;
    final path = _path(at);
    final text = jsonEncode(doc.toJson());
    // Held against the document as its write starts, and nothing awaited
    // before the text is the file's: a reader in between must not load a
    // second document for the address, whose changes this one's would then
    // overwrite.
    _documents[at] = (doc: doc, text: text);
    try {
      final dir = config.fs.directory(p.dirname(path));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      await config.documents.write(path, text);
    } catch (_) {
      // A write that failed is not what the file holds.
      _documents[at] = previous;
      rethrow;
    }
  }

  /// Waits for every write started here to land: a closing hub calls it so
  /// none outlives the files it wrote to.
  Future<void> settle() => _persisting.settle();

  void Function() watch(
    SettingAddress at, {
    required void Function() onChange,
  }) {
    final list = _listeners.putIfAbsent(at, () => [])..add(onChange);
    return () {
      // Called twice, or after the device's copies went: only the list this
      // listener joined is the one to prune, never a newer one for the key.
      if (!identical(_listeners[at], list)) return;
      list.remove(onChange);
      if (list.isEmpty) _listeners.remove(at);
    };
  }

  /// Drops what is held of [deviceId]'s data, as unpairing does: its replica
  /// folder goes and nothing of it is left to read, nor under the files' own
  /// cached texts. A write already on its way lands first, so it cannot put
  /// a file back into the folder that is going.
  Future<void> forget(String deviceId) async {
    await _persisting.settle();
    _documents.removeWhere((at, _) => at.origin.deviceId == deviceId);
    _listeners.removeWhere((at, _) => at.origin.deviceId == deviceId);
    _connected.remove(deviceId);
    final folder = p.join(config.syncDir, deviceId);
    config.documents.forgetTree(folder);
    try {
      final replica = config.fs.directory(folder);
      if (replica.existsSync()) await replica.delete(recursive: true);
    } catch (e) {
      logFailure("data", "the replica folder of $deviceId stayed", e);
    }
  }

  /// Whether [at] names one document the store holds: a peer sends the
  /// address it names, so each of its names must be one a file may be filed
  /// under, and the level must be the one they say.
  static bool holds(SettingAddress at) {
    if (!at.origin.isHere && !_isDataName(at.origin.deviceId ?? "")) {
      return false;
    }
    if (at.project case final project? when !_isDataName(project)) {
      return false;
    }
    if (at.chat case final chat? when !_isDataName(chat)) return false;
    return switch (at.scope) {
      SettingScope.app => at.project == null && at.chat == null,
      SettingScope.project => at.chat == null,
      SettingScope.chat => at.chat != null,
    };
  }

  static bool _inMemory(SettingAddress at) =>
      !at.origin.isHere && at.scope == SettingScope.chat;

  /// The file [at]'s document is kept in; asked only where it is not
  /// [_inMemory].
  String _path(SettingAddress at) {
    final SettingAddress(:origin, :project, :chat) = at;
    final device = origin.deviceId;
    if (device != null) _checkDataName(device, "device id");
    if (project != null) _checkDataName(project, "project");
    if (chat != null) _checkDataName(chat, "chat");
    if (device != null) {
      final file = at.scope == SettingScope.app
          ? "settings.json"
          : "${project ?? defaultProjectDir}.json";
      return p.join(
        config.syncDir,
        device,
        DataNamespace.of(at.scope).name,
        file,
      );
    }
    return switch (at.scope) {
      SettingScope.app => config.settingsFile,
      SettingScope.project => config.projectSettingsFile(project: project),
      SettingScope.chat => config.metaFile(
        chat ??
            (throw ArgumentError.value(
              chat,
              "chat",
              "a chat document needs its chat",
            )),
        project: project,
      ),
    };
  }

  static Map<String, Object?>? _parse(String? text, DataNamespace namespace) {
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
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
    return null;
  }

  void _notify(SettingAddress at) {
    final list = _listeners[at];
    if (list == null) return;
    // Telling is not part of the write: a listener that throws must not fail
    // a write that has landed, nor keep the rest from being told.
    for (final listener in [...list]) {
      try {
        listener();
      } catch (e) {
        logFailure("data", "a listener of ${at.scope.name} settings threw", e);
      }
    }
  }
}

typedef _Held = ({SettingsDocument doc, String? text});
