import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/speech_text.dart"
    show SentenceSplitter, isSpeechSpace;
import "package:entoli_core/model/voice.dart";
import "package:flutter/foundation.dart" show ChangeNotifier, ValueListenable;

import "spoken_wave.dart";

/// How fast Read Aloud reads, as the bar offers it: a share of whatever the
/// engine reads at of its own.
enum ReadAloudSpeed {
  slow(0.75),
  normal(1.0),
  fast(1.5);

  const ReadAloudSpeed(this.rate);

  final double rate;

  /// What the menu calls it.
  Phrase get label => switch (this) {
    slow => Phrase((tr) => tr.view.speedSlow),
    normal => Phrase((tr) => tr.view.speedNormal),
    fast => Phrase((tr) => tr.view.speedFast),
  };
}

/// One message being read out, as the bar draws it: how far it has got, and
/// what the controls are doing.
///
/// **The engine is the one being steered, not a second one.** None of them can
/// jump inside speech already made, so a seek, and a rate change or a pause
/// where the engine has neither, are the rest said again from a word of the
/// message — which is what [_restart] is. The progress of the audio being played
/// is the session's own ([SpeechPlayback.progress]), counted over the batch it
/// was last handed; what the bar shows is that batch placed in the whole text.
class ReadAloudPlayback extends ChangeNotifier {
  ReadAloudPlayback({required this.stop});

  /// What leaving the bar does: the session and the notifier's state are
  /// [ReadAloud]'s to let go, since it is what started them.
  final Future<void> Function() stop;

  VoiceSession? _session;
  ValueListenable<double>? _playing;
  ValueListenable<double>? _loud;

  final _wave = SpokenWave();
  var _loudness = 0.0;

  /// Everything this reading says: the message as [speakable] left it.
  String _text = "";

  /// Whether the bar is up for this one: a message being read has the bar, the
  /// preview line in settings has none.
  var _barred = false;

  /// Where the batch with the engine starts, in characters of [_text].
  var _from = 0;

  var _progress = 0.0;
  var _paused = false;
  var _speed = ReadAloudSpeed.normal;

  /// Bumped whenever what is being said is replaced — a seek, a pause, a stop —
  /// so a loop still handing sentences over stops where it is instead of
  /// speaking the rest twice.
  var _run = 0;

  var _disposed = false;

  /// Where a paused reading starts again from, in characters, where the engine
  /// has to be told the rest rather than carried on. Null is an engine holding
  /// the audio itself.
  int? _held;

  /// Whether the bar shows: a message, being read, and not a settings preview.
  bool get shown => _barred;

  /// How far through the message reading has got, 0 to 1.
  double get progress => _progress;

  /// How loud what is being said is now, 0 to 1.
  double get loudness => _loudness;

  /// How loud each stretch of the message was when it was heard: see
  /// [SpokenWave.heights].
  List<double?> get heard => _wave.heights;

  bool get paused => _paused;

  ReadAloudSpeed get speed => _speed;

  /// Read [text] through [session]. [barred] is false for the preview line,
  /// which is read through the same session with no message to hang a bar
  /// under.
  Future<void> start({
    required String text,
    required VoiceSession session,
    required bool barred,
  }) async {
    _reset();
    final run = _run;
    _session = session;
    _text = text;
    _barred = barred;
    _playing = session.progress..addListener(_moved);
    _loud = session.loudness..addListener(_louder);
    _notify();
    // Nothing is playing yet, so the rate reaches everything about to be said;
    // what the engine answers for it is the rate it already had. The speed is
    // the one picked for the last reading: it is the user's, not the message's.
    if (_speed != ReadAloudSpeed.normal) await session.setRate(_speed.rate);
    if (_stale(session, run)) return;
    await _sayFrom(0);
  }

  /// Nothing is being read any more: the session itself is [ReadAloud]'s.
  void clear() {
    _reset();
    _notify();
  }

  Future<void> togglePause() async {
    final session = _session;
    if (session == null) return;
    if (_paused) {
      final held = _held;
      _paused = false;
      _held = null;
      if (held != null) {
        // The engine was stopped where it paused, so the rest is simply said.
        _from = held;
        _progress = _share(held);
        _loudness = 0;
        _wave.jumped();
      }
      _notify();
      if (held == null) {
        await session.resume();
      } else {
        await _sayFrom(held);
      }
      return;
    }
    // The loudness stays as it was, so the wave holds still under a pause.
    _paused = true;
    if (session.canPause) {
      // The engine holds what it is playing, and its own progress with it.
      await session.pause();
    } else {
      // The engine has no pause: say the rest again from the word it was on,
      // and stop handing over sentences that would be said the moment it was
      // told to start again.
      _held = _wordAt(_position);
      _run++;
      await session.stopSpeaking();
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    super.dispose();
  }

  /// Read again from the word at [fraction] of the message, 0 to 1.
  Future<void> seekTo(double fraction) async {
    final session = _session;
    if (session == null || _text.isEmpty) return;
    final share = fraction.isNaN ? 0.0 : fraction.clamp(0.0, 1.0);
    final at = _wordAt((share * _text.length).round());
    if (_paused) {
      // Where it will be read from when it goes on, which is all a seek can be
      // while nothing is being said. Said before the stop, so a resume landing
      // while the engine is still stopping reads the rest from here, rather
      // than asking an engine just told to stop to carry on.
      final stopped = _held == null;
      _held = at;
      _progress = _share(at);
      _loudness = 0;
      // Whatever was still being handed over belongs to the word before.
      _run++;
      _notify();
      if (stopped) await session.stopSpeaking();
      return;
    }
    await _restart(at);
  }

  /// Read at [speed] from here on.
  Future<void> setSpeed(ReadAloudSpeed speed) async {
    if (speed == _speed) return;
    _speed = speed;
    _notify();
    final session = _session;
    if (session == null) return;
    final run = _run;
    // True is the engine taking it under what it is already playing.
    if (await session.setRate(speed.rate)) return;
    // A seek or a stop while the rate was being asked for has said where to
    // read from already, at the rate this set.
    if (_stale(session, run)) return;
    if (_paused) {
      // Nothing is playing to say again: the word it starts from on resume is
      // what carries the new rate.
      _held ??= _wordAt(_position);
      _notify();
      return;
    }
    // The engine's rate reaches only what comes next, so the rest is said again.
    await _restart(_wordAt(_position));
  }

  /// Say the rest of the message from [at].
  Future<void> _restart(int at) async {
    final session = _session;
    if (session == null) return;
    final run = ++_run;
    // Before the stop rather than after it: the session clears its own progress
    // as it stops, and read through the old [_from] that would draw the wave
    // back at where the last batch started for a frame.
    _from = at;
    _progress = _share(at);
    _loudness = 0;
    _wave.jumped();
    _notify();
    await session.stopSpeaking();
    // A second seek, or a stop, while the engine was being stopped has said
    // where to read from already.
    if (_stale(session, run)) return;
    await _sayFrom(at);
  }

  /// Sentence by sentence, so the first is being read while the rest is still
  /// being generated: the same split the reply gets in voice mode.
  Future<void> _sayFrom(int at) async {
    final session = _session;
    if (session == null) return;
    final run = _run;
    final sentences = SentenceSplitter();
    for (final sentence in sentences.add(_text.substring(at), ended: true)) {
      // Stopped, paused or replaced while handing the rest over.
      if (_stale(session, run)) return;
      await session.speak(sentence);
    }
    final rest = sentences.flush();
    if (rest.isEmpty) return;
    if (_stale(session, run)) return;
    await session.speak(rest);
  }

  /// Whether the reading this call was for has been replaced since — by a
  /// seek, a stop, or another [start].
  bool _stale(VoiceSession session, int run) =>
      _session != session || _run != run;

  /// Nothing is being read: what [start] and [clear] both begin from.
  void _reset() {
    _playing?.removeListener(_moved);
    _playing = null;
    _loud?.removeListener(_louder);
    _loud = null;
    _loudness = 0;
    _wave.clear();
    _run++;
    _session = null;
    _text = "";
    _barred = false;
    _from = 0;
    _progress = 0;
    _paused = false;
    _held = null;
  }

  void _moved() {
    final total = _text.length;
    if (_paused || _session == null || total == 0) return;
    final said = (_chars / total).clamp(0.0, 1.0);
    _loudness = _loud?.value ?? 0;
    if (said == _progress) return;
    _progress = said;
    // Engines set loudness before progress, so this is the loudness here.
    _wave.hear(said, _loudness);
    _notify();
  }

  /// Only the bar being read on follows loudness alone; the wave is fed as
  /// reading moves, so a stretch is not told another one's loudness.
  void _louder() {
    final loudness = _loud?.value ?? 0;
    if (_paused || _session == null || loudness == _loudness) return;
    _loudness = loudness;
    _notify();
  }

  /// Where reading has got to in the message, in characters: the start of the
  /// batch the engine has, plus how much of that batch it has played.
  double get _chars {
    final within = (_playing?.value ?? 0).clamp(0.0, 1.0);
    return _from + within * (_text.length - _from);
  }

  /// Where reading has got to in the message, in characters.
  int get _position => _chars.round().clamp(0, _text.length);

  /// Where [chars] of the message is, as a share of the whole.
  double _share(int chars) => _text.isEmpty ? 0 : chars / _text.length;

  /// Where the word holding [position] starts: reading again from it says that
  /// word rather than the one after it.
  int _wordAt(int position) {
    final text = _text;
    if (text.isEmpty) return 0;
    // Past the end is the last word, rather than nowhere at all.
    final last = text.length - 1;
    var at = position.clamp(0, last);
    // Back over the gap before it, then to the start of the word itself.
    while (at > 0 && isSpeechSpace(text.codeUnitAt(at))) {
      at--;
    }
    while (at > 0 && !isSpeechSpace(text.codeUnitAt(at - 1))) {
      at--;
    }
    return at;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
