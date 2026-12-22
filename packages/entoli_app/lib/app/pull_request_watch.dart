import "dart:async";

import "package:clock/clock.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../data/pull_requests/pull_request_finder.dart";
import "../providers.dart";
import "selection.dart";

/// Keeps each chat's pull requests current: looked up as its turn starts, for
/// what was merged since the last one, as it ends, for what it opened, when it
/// is opened after thirty seconds, and every three minutes for the five most
/// recently updated chats.
class PullRequestWatch {
  PullRequestWatch(
    this._repo,
    this._finder,
    this._turns, {
    required this._onChanged,
    this._clock = const Clock(),
  }) : _running = _turns.value {
    _turns.addListener(_turnsChanged);
    _timer = Timer.periodic(_every, (_) => unawaited(_refreshRecent()));
  }

  static const _openAfter = Duration(seconds: 30);
  static const _every = Duration(minutes: 3);
  static const _recent = 5;

  final ChatRepository _repo;
  final PullRequestFinder _finder;
  final ValueListenable<Set<String>> _turns;
  final VoidCallback _onChanged;
  final Clock _clock;

  Set<String> _running;
  bool _disposed = false;
  late final Timer _timer;

  /// When each chat was last looked up.
  final _lookedUp = <String, DateTime>{};

  /// Whether the three-minute sweep is still running.
  bool _refreshingRecent = false;

  /// One chat is looked up at a time, however many ask: [_lastLookup] is
  /// the end of the line, and [_waiting] who is in it or being looked up.
  Future<void> _lastLookup = Future.value();
  final _waiting = <String>{};

  void _turnsChanged() {
    final now = _turns.value;
    now.difference(_running).forEach(refresh);
    _running.difference(now).forEach(refresh);
    _running = now;
  }

  /// The chat was opened: looks it up unless it was looked up in the last
  /// thirty seconds.
  Future<void> opened(String chatId) {
    if (_disposed) return Future.value();
    final last = _lookedUp[chatId];
    if (last != null) {
      final since = _clock.now().difference(last);
      if (!since.isNegative && since < _openAfter) return Future.value();
    }
    return refresh(chatId);
  }

  /// Looks the five most recently updated chats up.
  Future<void> _refreshRecent() async {
    if (_disposed || _refreshingRecent) return;
    _refreshingRecent = true;
    try {
      final chats = [...await _repo.listChats()]
        ..sort((a, b) {
          final byUpdated = b.updatedAt.compareTo(a.updatedAt);
          return byUpdated != 0 ? byUpdated : a.id.compareTo(b.id);
        });
      if (_disposed) return;
      await Future.wait([
        for (final chat in chats.take(_recent)) refresh(chat.id),
      ]);
    } on Object catch (e) {
      logFailure("pull requests", "could not refresh recent chats", e);
    } finally {
      _refreshingRecent = false;
    }
  }

  Future<void> refresh(String chatId) {
    if (_waiting.add(chatId)) {
      _lastLookup = _lastLookup.then((_) => _lookUp(chatId));
    }
    return _lastLookup;
  }

  Future<void> _lookUp(String chatId) async {
    try {
      if (_disposed) return;
      // A copy kept of another device's chat is that device's to look up.
      if (await _repo.isCopy(chatId)) return;
      final chat = await _repo.loadState(chatId);
      if (chat == null) return;
      final found = await _finder.find(chat);
      if (_disposed || listEquals(found, chat.pullRequests)) return;
      await _repo.setPullRequests(chatId, found);
      if (!_disposed) _onChanged();
    } on Object catch (e) {
      logFailure("pull requests", "could not refresh $chatId", e);
    } finally {
      _waiting.remove(chatId);
      _lookedUp[chatId] = _clock.now();
    }
  }

  void dispose() {
    _disposed = true;
    _timer.cancel();
    _turns.removeListener(_turnsChanged);
  }
}

/// Read once at startup, and listening from then on.
final pullRequestWatchProvider = Provider<PullRequestWatch>((ref) {
  final watch = PullRequestWatch(
    ref.watch(chatRepositoryProvider),
    PullRequestFinder(ref.watch(appConfigProvider), ref.watch(shellProvider)),
    ref.watch(agentBackendProvider).runningTurns,
    onChanged: () => ref.invalidate(chatListProvider),
    clock: ref.watch(clockProvider),
  );
  ref.onDispose(watch.dispose);
  ref.listen(selectedChatIdProvider, (_, id) {
    if (id != null) unawaited(watch.opened(id));
  }, fireImmediately: true);
  return watch;
});
