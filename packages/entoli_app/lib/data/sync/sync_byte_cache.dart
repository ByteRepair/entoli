import "dart:typed_data";

/// RAM-only cache of mirrored attachments, bounded by bytes rather than
/// entries; least-recently-used by touch on get, the bound evicting
/// oldest-first.
class SyncByteCache {
  static const _capacity = 64 * 1024 * 1024;

  final _entries = <String, Uint8List>{};
  var _held = 0;

  var _tick = 0;
  var _all = 0;
  final _droppedChats = <String, int>{};
  final _droppedResources = <String, int>{};

  /// A version for an in-flight fetch: any drop touching its resource, its
  /// chat or the whole cache raises it above what the fetch started with.
  int versionOf(String chatId, String resource) {
    var version = _all;
    final chat = _droppedChats[chatId] ?? 0;
    if (chat > version) version = chat;
    final dropped = _droppedResources["$chatId/$resource"] ?? 0;
    if (dropped > version) version = dropped;
    return version;
  }

  void putIfCurrent(
    String chatId,
    String resource,
    Uint8List bytes,
    int version,
  ) {
    if (versionOf(chatId, resource) == version) put(chatId, resource, bytes);
  }

  bool has(String chatId, String resource) =>
      _entries.containsKey("$chatId/$resource");

  Uint8List? get(String chatId, String resource) {
    final key = "$chatId/$resource";
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    return value;
  }

  void put(String chatId, String resource, Uint8List bytes) {
    final key = "$chatId/$resource";
    final previous = _entries.remove(key);
    if (previous != null) _held -= previous.length;
    _entries[key] = bytes;
    _held += bytes.length;
    while (_held > _capacity && _entries.isNotEmpty) {
      final evictedKey = _entries.keys.first;
      _held -= _entries.remove(evictedKey)!.length;
    }
  }

  void drop(String chatId) {
    _droppedChats[chatId] = ++_tick;
    final prefix = "$chatId/";
    _droppedResources.removeWhere((key, _) => key.startsWith(prefix));
    for (final key
        in _entries.keys.where((k) => k.startsWith(prefix)).toList()) {
      _held -= _entries.remove(key)!.length;
    }
  }

  /// One resource gone stale — an artifact re-published on the home device,
  /// which a mirror sees as the record naming it.
  void dropResource(String chatId, String resource) {
    _droppedResources["$chatId/$resource"] = ++_tick;
    final removed = _entries.remove("$chatId/$resource");
    if (removed != null) _held -= removed.length;
  }

  void dispose() {
    _all = ++_tick;
    _droppedChats.clear();
    _droppedResources.clear();
    _entries.clear();
    _held = 0;
  }
}
