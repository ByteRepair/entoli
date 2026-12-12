import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show KeepAliveLink;

import "../providers.dart";

/// Which chats' controllers stay in memory once nothing watches them: the
/// [kept] most recently selected, and any that is working. The rest are let
/// go at the next selection or turn end, so a long session does not hold
/// every chat it opened.
///
/// Letting go only closes a keep-alive: a controller something still
/// listens to (a page, voice, a mirror being served, a headless send) lives
/// until that listener leaves.
class OpenChats {
  OpenChats(this._busy) {
    _busy.addListener(_sweep);
  }

  static const kept = 5;

  /// The chats with a turn running or a browser up. A controller's own
  /// [_Held.working] covers what outlasts these: a room still settling, a
  /// background job, a turn being started, an automatic compaction.
  final ValueListenable<Set<String>> _busy;

  /// Most recent last.
  final _recent = <String>[];
  final _held = <String, _Held>{};

  /// A controller was built: kept until the next selection or turn end
  /// decides otherwise, since whoever built it is about to use it.
  void hold(
    String chatId, {
    required KeepAliveLink Function() keepAlive,
    required bool Function() working,
  }) => _held[chatId] = _Held(keepAlive, working)..link = keepAlive();

  /// [chatId]'s controller was disposed.
  void dropped(String chatId) => _held.remove(chatId);

  void selected(String? chatId) {
    if (chatId == null) return;
    _recent
      ..remove(chatId)
      ..add(chatId);
    if (_recent.length > kept) _recent.removeAt(0);
    _sweep();
  }

  void _sweep() {
    final busy = _busy.value;
    // A copy: reading a controller's state may rebuild it, which re-holds.
    for (final MapEntry(key: id, value: held) in [..._held.entries]) {
      held.keep(_recent.contains(id) || busy.contains(id) || held.working());
    }
  }

  void dispose() => _busy.removeListener(_sweep);
}

class _Held {
  _Held(this.keepAlive, this.working);

  final KeepAliveLink Function() keepAlive;
  final bool Function() working;
  KeepAliveLink? link;

  void keep(bool keep) {
    if (keep) {
      link ??= keepAlive();
    } else {
      link?.close();
      link = null;
    }
  }
}

/// Told of each selection by `SelectedChatId`, which builds on the
/// controllers and so cannot be imported here.
final openChatsProvider = Provider<OpenChats>((ref) {
  final open = OpenChats(ref.watch(busyChatsProvider));
  ref.onDispose(open.dispose);
  return open;
});
