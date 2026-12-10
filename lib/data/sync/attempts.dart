import "dart:async";

import "package:entoli_core/model/log.dart";

/// The connections being made to paired devices: at most one per device, so
/// that two ways of reaching it settle on one, and a disconnect has
/// something to stop.
class Attempts {
  final _inFlight = <String, Attempt>{};

  /// Dials [deviceId] by [work], or joins the attempt already in flight,
  /// unless this one [wakes] the device and that one does not.
  Future<void> dial(
    String deviceId,
    Future<void> Function(Attempt attempt) work, {
    bool wakes = false,
  }) {
    final ours = _inFlight[deviceId];
    final joined = ours != null && (ours.wakes || !wakes) ? ours : null;
    return (joined ?? _start(deviceId, work, wakes: wakes))._outcome.future;
  }

  /// Answers a dial from [deviceId] by [work]. An attempt in flight gives
  /// way, unless it has reached the device and [ourDialStands]: then this
  /// waits for it, and answers only if it fails.
  ///
  /// Two devices dialling each other must disagree on [ourDialStands], or
  /// each closes the connection the other keeps.
  Future<void> answer(
    String deviceId,
    Future<void> Function(Attempt attempt) work, {
    required bool ourDialStands,
  }) async {
    final ours = _inFlight[deviceId];
    if (ours != null && ours._reached && ourDialStands) {
      try {
        return await ours._outcome.future;
      } catch (_) {
        // Ours came to nothing, so theirs is the one to take.
      }
    }
    // A device that dials is awake.
    await _start(deviceId, work, wakes: true)._outcome.future;
  }

  /// Stops the attempt at [deviceId]. Whoever waits on it hears of no
  /// failure, there being none.
  void cancel(String deviceId) => _inFlight.remove(deviceId)?._cancel();

  void cancelAll() => _inFlight.keys.toList().forEach(cancel);

  Attempt _start(
    String deviceId,
    Future<void> Function(Attempt attempt) work, {
    required bool wakes,
  }) {
    final attempt = Attempt._(deviceId, wakes: wakes);
    final replaced = _inFlight[deviceId];
    _inFlight[deviceId] = attempt;
    replaced?._replacedBy(attempt);
    unawaited(
      attempt._run(work).whenComplete(() {
        if (identical(_inFlight[deviceId], attempt)) _inFlight.remove(deviceId);
      }),
    );
    return attempt;
  }
}

/// One try at connecting to a paired device.
class Attempt {
  Attempt._(this.deviceId, {required this.wakes}) {
    // An attempt nobody is waiting on may still fail.
    _outcome.future.ignore();
  }

  final String deviceId;

  /// Whether it may wake a device that is asleep.
  final bool wakes;
  final _outcome = Completer<void>();
  final _closers = <Future<void> Function()>[];
  bool _reached = false;

  /// The device was found, and is about to hear from this attempt.
  void reached() => _reached = true;

  /// Throws where this attempt was stopped: its work may have got through
  /// to the other device anyway, and must not go on to connect it.
  void check() {
    if (_outcome.isCompleted) throw const AttemptCancelled();
  }

  /// Has stopping this attempt [close] what it is connecting over.
  void closeOnStop(Future<void> Function() close) {
    _closers.add(close);
    if (_outcome.isCompleted) _closeAll();
    check();
  }

  Future<void> _run(Future<void> Function(Attempt attempt) work) async {
    try {
      await work(this);
      if (!_outcome.isCompleted) _outcome.complete();
    } catch (error, stack) {
      if (!_outcome.isCompleted) _outcome.completeError(error, stack);
    }
  }

  void _cancel() => _stop(Future.value());

  void _replacedBy(Attempt next) => _stop(next._outcome.future);

  /// Ends this attempt early, with [outcome] for whoever waits on it.
  void _stop(Future<void> outcome) {
    if (_outcome.isCompleted) return outcome.ignore();
    _outcome.complete(outcome);
    _closeAll();
  }

  void _closeAll() {
    for (final close in _closers) {
      unawaited(
        close().catchError(
          (Object error) =>
              logFailure("sync", "closing a stopped connection", error),
        ),
      );
    }
    _closers.clear();
  }
}

/// The attempt was called off, which unwinds its work.
class AttemptCancelled implements Exception {
  const AttemptCancelled();

  @override
  String toString() => "the connection was cancelled";
}
