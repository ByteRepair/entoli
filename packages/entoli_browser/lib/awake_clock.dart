import "dart:async";

/// Time the machine has been awake, as far as this process saw it.
///
/// A periodic tick adds the wall-clock time since the last one. A gap longer
/// than [suspendGap] is the machine asleep or this process frozen rather than
/// idle time: it is dropped and [onResume] runs instead.
class AwakeClock {
  AwakeClock({
    this.tick = const Duration(seconds: 1),
    this.suspendGap = const Duration(seconds: 10),
    DateTime Function()? now,
    this.onResume,
  }) : _now = now ?? DateTime.now;

  final Duration tick;
  final Duration suspendGap;
  final DateTime Function() _now;
  final void Function(Duration suspended)? onResume;

  Duration _awake = Duration.zero;
  DateTime? _last;
  Timer? _timer;

  Duration get elapsed => _awake;

  bool get running => _timer != null;

  void start() {
    if (_timer != null) return;
    _last = _now();
    _timer = Timer.periodic(tick, (_) => sample());
  }

  /// Take one reading: adds the time since the last, or drops a sleep gap and
  /// reports it.
  void sample() {
    final last = _last;
    final now = _now();
    if (last == null) {
      _last = now;
      return;
    }
    _last = now;
    final delta = now.difference(last);
    if (delta.isNegative) return;
    if (delta > suspendGap) {
      onResume?.call(delta);
      return;
    }
    _awake += delta;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _last = null;
  }
}
