import "peers.dart";

/// What this device follows on its peers: kept across a disconnect, and asked
/// for again whenever the peer holding it is back.
class Follows<K> {
  Follows(this._open);

  /// Asks [peer] for [key], from what is held of it here.
  final void Function(LivePeer peer, K key) _open;

  final _keys = <K>{};

  Iterable<K> get all => _keys;

  bool contains(K key) => _keys.contains(key);

  /// From now on, and from [on] at once where it is up.
  void follow(K key, LivePeer? on) {
    _keys.add(key);
    if (on != null) _open(on, key);
  }

  void unfollow(K key) => _keys.remove(key);

  /// Asks [peer] again for those followed that [these] names.
  void reopen(LivePeer peer, bool Function(K key) these) {
    for (final key in [..._keys.where(these)]) {
      _open(peer, key);
    }
  }

  void clear() => _keys.clear();
}
