import "dart:typed_data";

import "library.dart" show TinyAsrSession;

/// What tinylid answers: the language spoken, and how likely; null where it
/// heard no speech.
typedef DetectLanguage = ({String code, double p})? Function(Float32List audio);

/// The audio of a session whose language is not chosen yet, held until
/// tinylid has heard enough to choose: from [first] seconds on, asked again
/// each [every] seconds, taken once it is [sure], or whatever it says by
/// [patience] seconds of speech. Silence is let go of rather than held.
class TinyAsrDetection {
  TinyAsrDetection(
    this._detect, {
    this.first = 3,
    this.every = 1,
    this.sure = 0.6,
    this.patience = 8,
  });

  final DetectLanguage _detect;
  final double first;
  final double every;
  final double sure;
  final double patience;

  static const _rate = TinyAsrSession.sampleRate;

  final _held = <Float32List>[];
  var _samples = 0;
  var _askAt = 0.0;

  double get _seconds => _samples / _rate;

  /// [frame] held; the language and the held audio once one is chosen, after
  /// which this is spent.
  ({String language, List<Float32List> held})? add(Float32List frame) {
    _held.add(frame);
    _samples += frame.length;
    if (_seconds < first || _seconds < _askAt) return null;
    _askAt = _seconds + every;
    switch (_detect(_all())) {
      case null:
        // No speech yet: keep only the last [every] seconds, which a word
        // may have started in.
        _keepLast((every * _rate).round());
        _askAt = first;
        return null;
      case (:final code, :final p) when p >= sure || _seconds >= patience:
        return (language: code, held: _take());
      case _:
        return null;
    }
  }

  /// At the end of the audio: a choice from what was held, or null where it
  /// held no speech; the held audio either way.
  ({String? language, List<Float32List> held}) settle() {
    final found = _samples == 0 ? null : _detect(_all());
    return (language: found?.code, held: _take());
  }

  Float32List _all() {
    final out = Float32List(_samples);
    var at = 0;
    for (final frame in _held) {
      out.setAll(at, frame);
      at += frame.length;
    }
    return out;
  }

  void _keepLast(int samples) {
    while (_held.length > 1 && _samples - _held.first.length >= samples) {
      _samples -= _held.removeAt(0).length;
    }
  }

  List<Float32List> _take() {
    final held = List.of(_held);
    _held.clear();
    _samples = 0;
    _askAt = 0;
    return held;
  }
}
