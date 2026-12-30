import "config.dart";
import "settings/address.dart";
import "settings/setting.dart" show SettingScope;

/// A kind of data the app keeps: the name it is filed and sent under, and the
/// settings level it holds.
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
  chatLog(SettingScope.chat);

  const DataNamespace(this.scope);

  /// The settings level its documents hold.
  final SettingScope scope;

  /// The namespaces the store holds, one per settings level: the only ones a
  /// peer's offer or write may name.
  static const documents = [settings, projectSettings, chatMeta];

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

/// Where one device's data of a namespace lives here: a file this device owns,
/// a copy kept of another device's, or memory alone.
enum DataRetention {
  /// This device's own files, which every install reads and writes.
  owned,

  /// A copy of another device's, kept so the data can be read and the device
  /// answered for while it is away.
  kept,

  /// Nothing on disk: read and written in memory, gone with the process.
  memory,
}

/// What [DataNode] is handed to find and write its files: the config that
/// names them, and this device's id, which a document stamps on its changes.
typedef DataHost = ({AppConfig config, String? deviceId});

/// One namespace's data as the store keeps it: what it is, where this device
/// keeps it, and how its bytes are made, landed and dropped.
///
/// [AppData] holds the address space, the lifetime of what is read and the
/// order writes land in; the node owns the rest, so no part of the store has to
/// ask which namespace it is being asked about.
abstract class DataNode<V> {
  const DataNode(this.namespace);

  /// The namespace its data is of.
  final DataNamespace namespace;

  /// Where [at]'s data lives here.
  DataRetention retention(SettingAddress at);

  /// The file [at]'s data is kept in. There is none where [retention] is
  /// [DataRetention.memory], and nothing asks where it is.
  String path(AppConfig config, SettingAddress at);

  /// [text] as [at]'s data, or what there is where the file held nothing.
  V decode(DataHost host, String? text, SettingAddress at);

  /// [value] as its file holds it.
  String encode(V value, SettingAddress at);

  /// Puts [text] where [path] says, making what it is filed in.
  ///
  /// The store holds a document's text the moment this is called, so nothing
  /// may be awaited before the text is its file's: a reader in between would
  /// find the held text and the file apart and load a second document.
  Future<void> write(DataHost host, SettingAddress at, String text);

  /// Drops what is kept of [deviceId], as unpairing does; nothing for a node
  /// that keeps nothing of another device's.
  Future<void> forget(DataHost host, String deviceId) async {}
}

/// Whether [name] is one path segment data may be filed under, as a device,
/// project or chat names it: a peer's offer names all three, and none of them
/// may lead out of the directory it is written in.
bool isDataName(String name) =>
    name.isNotEmpty &&
    name != "." &&
    name != ".." &&
    !name.contains("/") &&
    !name.contains("\\") &&
    !name.contains("\u0000");

void checkDataName(String value, String what) {
  if (!isDataName(value)) {
    throw ArgumentError.value(value, what, "not a data name");
  }
}
