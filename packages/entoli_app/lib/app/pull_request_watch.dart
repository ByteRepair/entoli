import "dart:async";

import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../data/pull_requests/pull_request_finder.dart";
import "../providers.dart";

/// Keeps each chat's pull requests current: looked up as its turn ends, and
/// again at launch and on coming back to the app while one is open, since it
/// is merged on its host.
class PullRequestWatch {
  PullRequestWatch(
    this._repo,
    this._finder,
    this._turns, {
    required this._chats,
    required this._onChanged,
  }) : _running = _turns.value {
    _turns.addListener(_turnsChanged);
  }

  final ChatRepository _repo;
  final PullRequestFinder _finder;
  final ValueListenable<Set<String>> _turns;

  /// Every chat, as the sidebar lists them; [_onChanged] is that list no
  /// longer being right.
  final Future<List<ChatState>> Function() _chats;
  final VoidCallback _onChanged;

  Set<String> _running;
  bool _disposed = false;

  /// One chat is looked up at a time, however many ask: [_lastLookup] is
  /// the end of the line, and [_waiting] who is in it.
  Future<void> _lastLookup = Future.value();
  final _waiting = <String>{};

  void _turnsChanged() {
    final now = _turns.value;
    _running.difference(now).forEach(refresh);
    _running = now;
  }

  /// Looks every chat with an open one up again.
  Future<void> refreshOpen() async {
    try {
      for (final chat in await _chats()) {
        if (chat.pullRequests.any((pr) => pr.isOpen)) refresh(chat.id);
      }
    } on Object catch (e) {
      logFailure("pull requests", "could not list the chats", e);
    }
    await _lastLookup;
  }

  /// Looks [chatId]'s up, once those asked for before it are done.
  Future<void> refresh(String chatId) {
    if (_waiting.add(chatId)) {
      _lastLookup = _lastLookup.then((_) => _lookUp(chatId));
    }
    return _lastLookup;
  }

  Future<void> _lookUp(String chatId) async {
    _waiting.remove(chatId);
    if (_disposed) return;
    try {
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
    }
  }

  void dispose() {
    _disposed = true;
    _turns.removeListener(_turnsChanged);
  }
}

/// Read once at startup, and listening from then on.
final pullRequestWatchProvider = Provider<PullRequestWatch>((ref) {
  final watch = PullRequestWatch(
    ref.watch(chatRepositoryProvider),
    PullRequestFinder(ref.watch(appConfigProvider), ref.watch(shellProvider)),
    ref.watch(agentBackendProvider).runningTurns,
    chats: () => ref.read(chatListProvider.future),
    onChanged: () => ref.invalidate(chatListProvider),
  );
  ref.listen(appResumesProvider, (_, _) => unawaited(watch.refreshOpen()));
  ref.onDispose(watch.dispose);
  return watch;
});
