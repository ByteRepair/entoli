import "dart:math" as math;

/// [amplitude] — the RMS of samples in -1..1 — as decibels full scale, which is
/// the scale a microphone's own numbers land on: a quiet room around -50, and
/// someone talking at arm's length around -20. Silence is a floor rather than
/// negative infinity, since what reads this does arithmetic on it.
double decibels(double amplitude) =>
    20 * math.log(math.max(amplitude, _quietest)) / math.ln10;

/// -100 dB, which is quieter than any microphone's own noise.
const _quietest = 1e-5;

/// Whether an utterance was loud enough to have been meant for the phone, from
/// the loudness measured while it was heard.
///
/// Not a single absolute number in here: `onRmsChanged`'s documented -2 to 10
/// is a typical range and not a contract, so the bar is a share of the loudest
/// voice heard, which decays, and nothing is refused until one is heard. The
/// floor is the quietest reading of the last two blocks rather than an
/// average, since a floor that follows what it hears climbs into a long
/// sentence.
class LoudnessGate {
  /// Of the loudest utterance measured, what a later one has to reach: well
  /// under a half, so the same person speaking more quietly still carries.
  static const _share = 0.4;

  /// What the level is multiplied by at each judgement: slow enough that the
  /// bar holds across a conversation, fast enough to forget one shout.
  static const _forget = 0.93;

  /// Readings per block of the floor's memory: both engines report ten to
  /// thirty a second, so two blocks is a few seconds of room.
  static const _block = 48;

  double _floor = 0;
  bool _measured = false;

  double _thisBlock = double.infinity;
  double _lastBlock = double.infinity;
  int _seen = 0;

  /// How far above the floor this person turns out to be.
  double _voice = 0;

  /// The loudest anything has been, for the voiceprint: every reading counts
  /// toward it, unlike [_voice], because that has to move before anyone has
  /// said a word, and it fades.
  double _loudest = 0;
  static const _fade = 0.9995;

  /// The loudest reading of this utterance, above the floor; null for nothing
  /// measured, which the gate lets through rather than refuse.
  double? _peak;

  double _level = 0;

  /// One reading, in whatever units the engine behind it reports, so long as
  /// they are the same ones every time.
  void measure(double reading) {
    _thisBlock = math.min(_thisBlock, reading);
    if (++_seen >= _block) {
      _lastBlock = _thisBlock;
      _thisBlock = double.infinity;
      _seen = 0;
    }
    _floor = math.min(_thisBlock, _lastBlock);
    _measured = true;

    final above = math.max(0.0, reading - _floor);
    _peak = math.max(_peak ?? above, above);
    _loudest = math.max(_loudest * _fade, above);
    _level = _loudest > 0 ? (above / _loudest).clamp(0.0, 1.0) : 0;
  }

  /// Whether what has been heard since the last result was loud enough, for
  /// this person, to have been said to the phone. Ends the utterance either
  /// way, and is true where there is nothing to judge on: a gate that cannot
  /// measure has no business refusing.
  bool spoken() {
    final peak = _peak;
    _endUtterance();
    if (peak == null || !_measured) return true;
    // Decayed before the comparison rather than after it, so a bar that has
    // been refusing things comes down whether or not anything gets past it.
    _voice *= _forget;
    if (peak < _voice * _share) return false;
    _voice = math.max(_voice, peak);
    return true;
  }

  /// How loud it is now against the loudest it has been, 0 to 1 — what the
  /// voiceprint follows, relative for the same reason the bar is.
  double get level => _level;

  /// The microphone has been shut: the utterance in progress goes with it,
  /// while the floor and what has been learned stay.
  void quiet() => _endUtterance();

  void _endUtterance() {
    _peak = null;
    _level = 0;
  }
}
