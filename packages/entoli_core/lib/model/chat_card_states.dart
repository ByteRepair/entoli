import "dart:async";

import "chat_store.dart";
import "log.dart";
import "models.dart";

/// Every chat's `sm.json`, ahead of the disk. A press changes the copy here
/// at once and the file later ([save]), since a card pressed through a page
/// of results would otherwise be a write a second.
///
/// A change reads and replaces the copy with no await between, so a load
/// still in flight cannot overwrite a move that landed first, and two quick
/// presses both count. What is kept is the loaded value, not its future: a
/// future made in one zone (a widget test's fake clock) never completes
/// awaited in another.
class ChatCardStates {
  ChatCardStates(this._store, this._changed);

  final ChatStore _store;

  /// Told each chat's states once they changed, to send them on.
  final void Function(String chatId, CardStates states) _changed;

  /// A chat whose cards have sat still this long is written anyway: a
  /// desktop window left open behind another is neither left nor hidden.
  static const saveDelay = Duration(seconds: 10);

  final _now = <String, CardStates>{};
  final _loading = <String, Future<CardStates>>{};

  /// The chats changed since they were last written, each waiting out its
  /// [saveDelay].
  final _saves = <String, Timer>{};

  /// [chatId]'s states.
  Future<CardStates> of(String chatId) async {
    if (_now[chatId] case final now?) return now;
    final loading = _loading[chatId] ??= _store.loadCardStates(chatId);
    final loaded = await loading;
    // Forgotten while loading: kept no longer.
    if (_loading.remove(chatId) != loading && !_now.containsKey(chatId)) {
      return loaded;
    }
    return _now[chatId] ??= loaded;
  }

  /// Moves the card on [callId]'s result to [state], or back to as shown
  /// where it is null. The states as they now stand, or null where the move
  /// would make `sm.json` too large and was refused.
  Future<CardStates?> move(
    String chatId,
    String callId,
    Map<String, dynamic>? state,
  ) => _change(chatId, (now) => now.moved(callId, state));

  /// Keeps only the states of [callIds], the calls still in the log.
  Future<CardStates> keepOnly(String chatId, Set<String> callIds) async =>
      await _change(chatId, (now) => now.onlyFor(callIds)) ?? CardStates.none;

  Future<CardStates?> _change(
    String chatId,
    CardStates? Function(CardStates now) change,
  ) async {
    final now = await of(chatId);
    final next = change(_now[chatId] ?? now);
    if (next == null || next == now) return next;
    _now[chatId] = next;
    _saves[chatId]?.cancel();
    _saves[chatId] = Timer(saveDelay, () => unawaited(save(chatId)));
    _changed(chatId, next);
    return next;
  }

  /// Writes the `sm.json` of [chatId], or of every chat, where it changed
  /// since it was last written.
  Future<void> save([String? chatId]) => Future.wait([
    for (final id in chatId == null ? [..._saves.keys] : [chatId]) _save(id),
  ]);

  Future<void> _save(String chatId) async {
    final pending = _saves.remove(chatId);
    if (pending == null) return;
    pending.cancel();
    try {
      await _store.saveCardStates(chatId, _now[chatId]!);
    } catch (e) {
      logFailure("cards", "could not write $chatId's card states", e);
    }
  }

  /// Stops every pending write, as when the data directory is about to be
  /// replaced by a restore.
  void discard() {
    for (final timer in _saves.values) {
      timer.cancel();
    }
    _saves.clear();
  }

  /// Writes [chatId]'s states where they changed, then forgets them, as when
  /// its chat is closed. A move landing during the write keeps them.
  Future<void> unload(String chatId) async {
    await save(chatId);
    if (_saves.containsKey(chatId)) return;
    _now.remove(chatId);
    _loading.remove(chatId);
  }

  /// Forgets [chatId], which is being deleted: nothing of it is written.
  void forget(String chatId) {
    _saves.remove(chatId)?.cancel();
    _now.remove(chatId);
    _loading.remove(chatId);
  }
}
