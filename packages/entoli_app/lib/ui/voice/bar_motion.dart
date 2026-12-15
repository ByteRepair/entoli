import "dart:math" as math;

/// How the voiceprint's bars stand: each one's height at a moment, as a share
/// of the tallest there is.
sealed class BarMotion {
  const BarMotion();

  /// One cycle, at whose end the bars stand as at its start. Null where they
  /// do not move, so that nothing is kept running to draw the same frame.
  Duration? get period;

  /// The bar [along] the row, 0 to 1, at [phase] of the cycle. [level] is how
  /// loud whoever is talking is, null where that is not known.
  double height(double along, double phase, double? level);

  static const _rest = 0.08;

  /// A sine over whole turns, 0 to 1, so that a cycle closes.
  static double _wave(double turns) =>
      0.5 + 0.5 * math.sin(2 * math.pi * turns);
}

/// Short and flat: nothing is heard or said.
final class StillBars extends BarMotion {
  const StillBars();

  @override
  Duration? get period => null;

  @override
  double height(double along, double phase, double? level) => BarMotion._rest;
}

/// One after another, from the first to the last.
final class RisingBars extends BarMotion {
  const RisingBars();

  /// How far behind the first bar the last one rises, of a cycle.
  static const _spread = 0.6;

  @override
  Duration get period => const Duration(milliseconds: 1600);

  @override
  double height(double along, double phase, double? level) {
    final since = (phase - along * _spread) / (1 - _spread);
    final up = since <= 0 || since >= 1 ? 0.0 : math.sin(math.pi * since);
    return BarMotion._rest + 0.4 * up;
  }
}

/// A slow wave along them.
final class TravellingBars extends BarMotion {
  const TravellingBars();

  @override
  Duration get period => const Duration(milliseconds: 2400);

  @override
  double height(double along, double phase, double? level) =>
      0.12 + 0.3 * BarMotion._wave(phase - along);
}

/// A voice, tallest in the middle, over a slow breath.
final class VoicedBars extends BarMotion {
  const VoicedBars({required this.unknown});

  /// The level where the session cannot tell it.
  final double unknown;

  @override
  Duration get period => const Duration(milliseconds: 3800);

  @override
  double height(double along, double phase, double? level) {
    final middle = math.sin(math.pi * (0.1 + 0.8 * along));
    final breath = 0.12 + 0.08 * BarMotion._wave(phase);
    // Two waves at odds, so that no two bars beside each other move as one.
    final ripple =
        0.4 +
        0.35 * BarMotion._wave(4 * phase + 3 * along) +
        0.25 * BarMotion._wave(7 * phase - 5 * along);
    final loud = (level ?? unknown).clamp(0.0, 1.0);
    return middle * (breath + (1 - breath) * loud * ripple);
  }
}
