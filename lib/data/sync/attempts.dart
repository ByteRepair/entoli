import "dart:async";

import "package:entoli_core/model/log.dart";

/// The connections being made to paired devices, at most one per device, so
/// a second wish to reach one joins or replaces the first and a disconnect
/// has something to stop.
class Attempts {
  final _inFlight = <String, Attempt>{};

  Attempt? operator [](String deviceId) => _inFlight[deviceId];

  /// Runs [work] as the attempt to reach [deviceId]. One already in flight
  /// is stopped, and whoever waits on it waits on this one instead.
  Future<void> start(
    String deviceId,
    Future<void> Function(Attempt attempt) work, {
    required bool dialled,
  }) {
    final attempt = Attempt._(dialled: dialled);
    _inFlight[deviceId]?._replacedBy(attempt);
    _inFlight[deviceId] = attempt;
    unawaited(_run(deviceId, attempt, work));
    return attempt.outcome;
  }

  Future<void> _run(
    String deviceId,
    Attempt attempt,
    Future<void> Function(Attempt attempt) work,
  ) async {
    try {
      await work(attempt);
      attempt._succeed();
    } catch (error, stack) {
      attempt._fail(error, stack);
    } finally {
      if (identical(_inFlight[deviceId], attempt)) _inFlight.remove(deviceId);
    }
  }

  void cancel(String deviceId) => _inFlight.remove(deviceId)?._cancel();

  void cancelAll() => _inFlight.keys.toList().forEach(cancel);
}

/// One try at connecting to a paired device.
class Attempt {
  Attempt._({required this.dialled}) {
    // An attempt nobody is waiting on may still fail.
    _outcome.future.ignore();
  }

  /// Whether this device dialled, rather than answered the other's dial.
  final bool dialled;

  final _outcome = Completer<void>();
  final _routes = <Future<void> Function()>[];
  bool _stopped = false;

  /// Completes once connected. Throws [AttemptCancelled] where it was called
  /// off, and what went wrong where it failed.
  Future<void> get outcome => _outcome.future;

  /// Throws where this attempt was stopped: its work may have reached the
  /// other device anyway, and must not go on to connect it.
  void check() {
    if (_stopped) throw const AttemptCancelled();
  }

  /// Has stopping this attempt [close] what it is connecting over.
  void closeOnStop(Future<void> Function() close) {
    _routes.add(close);
    if (_stopped) _closeRoutes();
    check();
  }

  void _succeed() {
    if (!_outcome.isCompleted) _outcome.complete();
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (!_outcome.isCompleted) _outcome.completeError(error, stack);
  }

  void _cancel() {
    _fail(const AttemptCancelled());
    _stop();
  }

  void _replacedBy(Attempt next) {
    if (!_outcome.isCompleted) _outcome.complete(next.outcome);
    _stop();
  }

  void _stop() {
    _stopped = true;
    _closeRoutes();
  }

  void _closeRoutes() {
    for (final close in _routes) {
      unawaited(
        close().catchError(
          (Object error) =>
              logFailure("sync", "closing a stopped connection", error),
        ),
      );
    }
    _routes.clear();
  }
}

/// The attempt was called off, so there is no failure to report.
class AttemptCancelled implements Exception {
  const AttemptCancelled();

  @override
  String toString() => "the connection was cancelled";
}
