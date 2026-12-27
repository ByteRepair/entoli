import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show KeepAliveLink;

import "../providers.dart";

/// Letting go only closes a keep-alive: a controller something still listens
/// to (a page, voice, a mirror being served, a headless send) lives until
/// that listener leaves.
class OpenChats {
  OpenChats(this._busy) {
    _busy.addListener(_sweep);
  }

  static const kept = 5;

  /// The chats with a turn running or a browser up.
  final ValueListenable<Set<String>> _busy;

  /// Most recent last.
  final _recent = <String>[];
  final _held = <Object, _Held>{};

  /// A controller was built: kept until the next selection or turn end
  /// decides otherwise, since whoever built it is about to use it. Returns a
  /// token [dropped] takes — a chat has one holder per provider kept with it.
  Object hold(
    String chatId, {
    required KeepAliveLink Function() keepAlive,
    required bool Function() working,
  }) {
    final token = Object();
    _held[token] = _Held(chatId, keepAlive, working)..link = keepAlive();
    return token;
  }

  void dropped(Object token) => _held.remove(token);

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
    for (final held in [..._held.values]) {
      final id = held.chatId;
      held.keep(_recent.contains(id) || busy.contains(id) || held.working());
    }
  }

  void dispose() => _busy.removeListener(_sweep);
}

class _Held {
  _Held(this.chatId, this.keepAlive, this.working);

  final String chatId;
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
