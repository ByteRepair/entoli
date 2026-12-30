import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:audioplayers/audioplayers.dart";
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:path/path.dart" as p;

import "voice_strategies.dart";

/// Where a spoken sentence is written on its way to the player: the system's
/// temporary directory, not the cache the models are unpacked into, which on
/// Android is deliberately the *non*-evictable one.
String get _speechDir => p.join(Directory.systemTemp.path, "entoli-speech");

/// A [Speaker] whose audio is made somewhere else — a sherpa worker, a
/// provider — and played here: files written to a temp directory and played
/// through `audioplayers`. A subclass hands each sentence over with [queued]
/// and reports back with [generated], [lost] or [broke]; see
/// [SpeechFailures] for what is said then.
///
/// The player is what knows how far reading has got: a position within the
/// clip playing, and how long that clip is. What is still being made has no
/// length yet, so the whole is counted in characters — every sentence handed
/// to [speak] is part of it, and one already played brings the position on by
/// the share it was.
abstract class PlayingSpeaker implements Speaker {
  PlayingSpeaker() {
    _completes = _player.onPlayerComplete.listen((_) => unawaited(_ended()));
    _moves = _player.onPositionChanged.listen(_moved);
    _lastings = _player.onDurationChanged.listen(_lasting);
    // The bar's wave wants the position often enough to move, not once a frame:
    // the default updater asks the platform for it on every frame drawn.
    _player.positionUpdater = TimerPositionUpdater(
      getPosition: _player.getCurrentPosition,
      interval: const Duration(milliseconds: 100),
    );
    unawaited(_open());
  }

  final _player = AudioPlayer();
  late final StreamSubscription<void> _completes;
  late final StreamSubscription<Duration> _moves;
  late final StreamSubscription<Duration> _lastings;
  final _signals = StreamController<SpeechSignal>();
  final _progressOf = ValueNotifier<double>(0);

  /// Generated audio waiting its turn, and what is playing now. Speech is
  /// generated a sentence ahead of being heard, so there is always a queue.
  final _queue = <({String path, int chars})>[];
  var _playing = false;
  var _paused = false;

  /// The file being played, kept until something else is. `play` returns when
  /// playback *starts*, so deleting it there deleted a file still being read.
  String? _played;

  /// Bumped by [stop]. Audio generated before it is dropped rather than played
  /// into a silence the user asked for.
  var _generation = 0;
  int get generation => _generation;

  var _pending = 0;

  /// The sentences handed to the engine that have not come back yet, by how
  /// many characters each is: the answer names only its batch, so which of
  /// them it is for is the order they were asked in.
  final _awaiting = <int>[];

  /// Characters handed to [speak] since the last [stop], characters already
  /// heard, and characters of the clip playing.
  var _handed = 0;
  var _heard = 0;
  var _current = 0;

  /// The position and length within the clip playing, and how long a character
  /// takes to say, from the last clip that reported its length.
  var _position = Duration.zero;
  var _length = Duration.zero;
  var _perChar = const Duration(milliseconds: 60);

  var _rate = 1.0;

  /// See [SpeechFailures]: one sentence lost is not a broken engine.
  final _failures = SpeechFailures();

  var _closed = false;
  var _failed = false;

  bool get usable => !_closed && !_failed;

  /// Whether [batch] is still the one being spoken rather than one a [stop]
  /// or a [dispose] left behind.
  bool _current(int batch) => usable && batch == _generation;

  /// Nothing generating, queued or playing — what there is to report as
  /// silence, and what the controller puts the microphone back on.
  bool get _silent => _pending == 0 && _queue.isEmpty && !_playing;

  /// A player for one clip, heard to the end.
  AudioPlayer _newPlayer() {
    final player = AudioPlayer();
    player.onPlayerComplete.listen((_) {
      if (!identical(player, _player)) return;
      _letGo();
      unawaited(_playNext());
    });
    return player;
  }

  /// Lets [_player] go so the next clip gets one of its own.
  ///
  /// `audioplayers`'s darwin player is still tearing a finished clip down when
  /// its `complete` event arrives — a seek, then a release that replaces the
  /// current item — and a clip prepared on the same player inside that moment
  /// has the status observation it waits on invalidated: the prepared
  /// continuation is dropped, `play` never returns, and the reading stops for
  /// good after the sentence that finished. A player per clip keeps the two
  /// apart.
  void _letGo() {
    final played = _player;
    _player = null;
    if (played == null) return;
    _retired = _retired.then((_) async {
      try {
        await played.dispose();
      } catch (e) {
        logFailure("voice", "a spoken clip's player was not released", e);
      }
    });
  }

  /// Everything queued is dropped and nothing is playing: the reply is over,
  /// or was cut off.
  void _clearQueue() {
    for (final path in _queue) {
      unawaited(_discard(path));
    }
    _queue.clear();
    _playing = false;
  }

  /// The clip directory, there before the first clip is written into it.
  late final Future<void> _opened = _open();

  Future<void> _open() async {
    // Once per session rather than once per sentence, and emptied on the way
    // in: a session killed mid-reply leaves its files behind, and nothing else
    // ever comes back for them.
    final speech = Directory(_speechDir);
    if (speech.existsSync()) await speech.delete(recursive: true);
    await speech.create(recursive: true);
  }

  @override
  Stream<SpeechSignal> get signals => _signals.stream;

  @override
  ValueListenable<double> get progress => _progressOf;

  /// One sentence is on its way. Answers the batch it belongs to, which is
  /// what the answer must name.
  int queued(String text) {
    _pending++;
    _handed += text.length;
    _awaiting.add(text.length);
    return _generation;
  }

  void generated(int generation, Uint8List audio) {
    if (!_current(generation)) return;
    _pending--;
    final chars = _awaiting.isEmpty ? 0 : _awaiting.removeAt(0);
    _failures.spoke();
    unawaited(_enqueue(audio, chars));
  }

  /// The engine would not say that sentence, or said it in no audio at all.
  /// Named by the batch it was queued under, so one arriving after a stop is
  /// not counted against the batch that replaced it. [why] is what is said if
  /// this is the loss that makes it the engine.
  void lost(int generation, [Phrase? why]) {
    if (!usable || generation != _generation) return;
    _handed -= _awaiting.isEmpty ? 0 : _awaiting.removeAt(0);
    _report();
    _dropped(why);
  }

  /// The engine itself: nothing outstanding is coming. Left counted, the
  /// session would never say it had finished.
  void broke(Phrase message) {
    if (!usable) return;
    _failed = true;
    _pending = 0;
    for (final clip in _queue) {
      unawaited(_discard(clip.path));
    }
    _queue.clear();
    _awaiting.clear();
    _playing = false;
    _clearProgress();
    unawaited(_player.stop());
    _signals.add(SpeechFailed(message));
  }

  /// One sentence will not be heard. The session still has to be told when the
  /// rest of the reply has been.
  void _dropped([Phrase? why]) {
    if (_pending > 0) _pending--;
    if (_failures.dropped()) {
      broke(why ?? Phrase((tr) => tr.model.speechPlaybackKeepsFailing));
    } else if (_silent) {
      _signals.add(const SpeechSilent());
    }
  }

  Future<void> _enqueue(Uint8List audio, int chars) async {
    // shortcut: named .wav because WAV is what is asked of a provider; sniff
    // the bytes if one turns out to send something else.
    final path = p.join(
      _speechDir,
      "${DateTime.now().microsecondsSinceEpoch}.wav",
    );
    await File(path).writeAsBytes(audio);
    _queue.add((path: path, chars: chars));
    if (!_playing && !_paused) await _playNext();
  }

  Future<void> _playNext() async {
    if (!usable) return;
    await _discardPlayed();
    if (_paused || _queue.isEmpty) return;
    final next = _queue.removeAt(0);
    _playing = true;
    _played = next.path;
    _current = next.chars;
    _position = Duration.zero;
    _length = Duration.zero;
    _report();
    try {
      await _player.play(DeviceFileSource(next.path));
    } catch (_) {
      // One file the player would not take is one sentence rather than the
      // engine, and the rest of the reply is still worth hearing.
      _handed -= _current;
      _current = 0;
      _playing = false;
      if (!_current(batch)) return;
      _letGo();
      _dropped();
      if (!_failed && !_paused) await _playNext();
      return;
    }
    await _applyRate();
  }

  /// A clip was heard out: what it was a share of is behind us now.
  Future<void> _ended() async {
    _heard += _current;
    _current = 0;
    _position = Duration.zero;
    _length = Duration.zero;
    // Nothing is playing between one clip and the next, so a pause landing here
    // leaves the queue to [resume] rather than a finished clip to resume.
    _playing = false;
    _report();
    if (_queue.isEmpty) {
      if (_pending == 0) _signals.add(const SpeechSilent());
      return;
    }
    await _playNext();
  }

  void _moved(Duration position) {
    if (!_playing || _paused) return;
    _position = position;
    _report();
  }

  void _lasting(Duration length) {
    if (length <= Duration.zero) return;
    _length = length;
    if (_current > 0) {
      // Clamped to what a voice can say a character in, so a player's guess
      // at the length of a clip it has only just opened cannot skew the whole.
      final perChar = length.inMicroseconds / _current;
      _perChar = Duration(
        microseconds: perChar.clamp(20000.0, 200000.0).round(),
      );
    }
    _report();
  }

  /// Where reading has got to as a share of everything handed over: what has
  /// been heard, plus how far into the clip playing the player is.
  void _report() {
    if (_closed) return;
    if (_handed <= 0) {
      _progressOf.value = 0;
      return;
    }
    final within = _current == 0
        ? 0.0
        : _length > Duration.zero
        ? _current * _position.inMicroseconds / _length.inMicroseconds
        : _position.inMicroseconds / _perChar.inMicroseconds;
    final said = _heard + within.clamp(0.0, _current.toDouble());
    _progressOf.value = (said / _handed).clamp(0.0, 1.0);
  }

  void _clearProgress() {
    _handed = 0;
    _heard = 0;
    _current = 0;
    _position = Duration.zero;
    _length = Duration.zero;
    _progressOf.value = 0;
  }

  Future<void> _discardPlayed() async {
    final done = _played;
    _played = null;
    if (done != null) await _discard(done);
  }

  @override
  Future<void> stop() async {
    _generation++;
    _pending = 0;
    // A reply the user cut off is not a run of sentences the engine lost.
    _failures.spoke();
    for (final clip in _queue) {
      unawaited(_discard(clip.path));
    }
    _queue.clear();
    _awaiting.clear();
    _playing = false;
    _paused = false;
    _clearProgress();
    await _player.stop();
    await _discardPlayed();
  }

  @override
  bool get canPause => true;

  @override
  Future<void> pause() async {
    if (_paused) return;
    _paused = true;
    if (_playing) await _player.pause();
  }

  @override
  Future<void> resume() async {
    if (!_paused) return;
    _paused = false;
    if (_playing) {
      await _player.resume();
      await _applyRate();
    } else {
      // Stopped between two clips, or while the next was still being made.
      await _playNext();
    }
  }

  @override
  Future<bool> setRate(double rate) async {
    _rate = rate;
    // The player takes a new rate under what it is already playing — but not
    // while paused, where taking one starts the clip again.
    if (_playing && !_paused) await _applyRate();
    return true;
  }

  /// The rate the player reads at, which only a clip already playing takes: the
  /// one after it is played at [_rate] when it starts.
  Future<void> _applyRate() async {
    try {
      await _player.setPlaybackRate(_rate);
    } catch (_) {
      // A rate the player will not take is not a sentence lost: it reads at the
      // rate it already had.
    }
  }

  Future<void> _discard(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    // The player's own events outlive the stop, and [progress] goes with the
    // object, so nothing is left listening to them.
    await _completes.cancel();
    await _moves.cancel();
    await _lastings.cancel();
    await _player.stop();
    await _player.dispose();
    _progressOf.dispose();
    await _signals.close();
  }
}
