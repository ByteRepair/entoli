import "dart:async";

import "package:clock/clock.dart";

import "../../model/fifo_limit.dart";

/// Bounds in-flight [LlmClient.stream] calls across a turn and coordinates 429
/// backoff so a fan-out of sub-agents does not each retry into the same rate
/// limit: one gate is shared by the parent and its sub-agents, with backoff
/// growing across episodes and reset on any successful request.
class RateLimitGate {
  RateLimitGate({
    required this.maxConcurrent,
    this.initialBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(seconds: 60),
    this.maxRetryBudget = const Duration(minutes: 5),
  });

  /// How many [LlmClient.stream] calls may be in flight at once.
  final int maxConcurrent;

  final Duration initialBackoff;
  final Duration maxBackoff;
  final Duration maxRetryBudget;

  late final _places = FifoLimit<Object>(maxConcurrent);

  DateTime? _pausedUntil;
  int _episode = 0;
  DateTime? _firstRateLimitAt;

  /// Acquire a concurrency slot, waiting first for any active cooldown.
  Future<void> acquire() async {
    await awaitReady();
    await _places.acquire(Object());
  }

  /// Release a concurrency slot, to the first queued acquirer if any.
  void release() => _places.release();

  /// Blocks until the cooldown has expired; returns at once when not paused.
  Future<void> awaitReady() async {
    while (true) {
      final until = _pausedUntil;
      if (until == null) return;
      final remaining = until.difference(clock.now());
      if (remaining.isNegative || remaining == Duration.zero) return;
      await Future<void>.delayed(remaining);
    }
  }

  /// Records a 429 and returns the pause to wait out; one that lands during an
  /// active pause does not advance the backoff, since concurrent 429s are one
  /// episode.
  Duration onRateLimited() {
    final now = clock.now();
    _firstRateLimitAt ??= now;
    final alreadyPaused = _pausedUntil != null && now.isBefore(_pausedUntil!);
    if (alreadyPaused) return _pausedUntil!.difference(now);
    _episode++;
    final ms = initialBackoff.inMilliseconds * (1 << (_episode - 1));
    final backoff = Duration(
      milliseconds: ms > maxBackoff.inMilliseconds
          ? maxBackoff.inMilliseconds
          : ms,
    );
    _pausedUntil = now.add(backoff);
    return backoff;
  }

  /// Whether the 429 retry budget is spent; non-429 retryables go by
  /// `maxAttempts`.
  bool retryBudgetExhausted() {
    final first = _firstRateLimitAt;
    if (first == null) return false;
    return clock.now().difference(first) > maxRetryBudget;
  }

  /// Resets the backoff and cooldown, called after any successful request.
  void onSuccess() {
    _episode = 0;
    _pausedUntil = null;
    _firstRateLimitAt = null;
  }
}
