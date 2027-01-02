import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/voice.dart" show voiceFailed;
import "package:entoli_core/model/wav.dart" show loudnessOf;
import "package:audioplayers/audioplayers.dart";
import "package:flutter/foundation.dart" show ValueListenable;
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
    unawaited(_opened);
  }

  /// The player holding the clip playing now, made for that clip and let go
  /// when it ends: see [_letGo].
  AudioPlayer? _player;

  /// Each letting go waits for the one before, so one future covers the lot.
  Future<void> _retired = Future<void>.value();

  /// What the player of the clip playing reports: cancelled in [_letGo], and
  /// guarded by identity in case an event is already on its way.
  StreamSubscription<void>? _completes;
  StreamSubscription<Duration>? _moves;
  StreamSubscription<Duration>? _lastings;

  final _signals = StreamController<SpeechSignal>();
  final _progress = SpeechProgress();

  /// Generated audio waiting its turn, with how many characters of speech it
  /// is, and what is playing now. Speech is generated a sentence ahead of being
  /// heard, so there is always a queue.
  final _queue = <({String path, int chars, Float32List loudness})>[];
  var _playing = false;
  var _paused = false;

  /// A clip is being made ready: the player holds nothing just then, and the
  /// next clip in the queue is this call's to start, not an arriving
  /// [generated]'s.
  var _advancing = false;

  /// The file being played, kept until something else is. `play` returns when
  /// playback *starts*, so deleting it there deleted a file still being read.
  String? _played;

  /// Bumped by [stop]. Audio generated before it is dropped rather than played
  /// into a silence the user asked for.
  var _generation = 0;
  int get generation => _generation;

  /// The sentences handed to the engine that have not come back yet, by how
  /// many characters each is: the answer names only its batch, so which of
  /// them it is for is the order they were asked in.
  final _awaiting = <int>[];

  /// Clips of this batch generated and still being written to a file: out of
  /// [_awaiting] and not yet in [_queue], but still to be heard.
  var _writing = 0;

  /// Characters of the clip playing, and how loud it is through its length.
  var _chars = 0;
  var _loudness = Float32List(0);

  /// The position and length within the clip playing, and how long a character
  /// takes to say, from the last clip that reported its length.
  var _position = Duration.zero;
  var _length = Duration.zero;
  var _perChar = const Duration(milliseconds: 60);

  var _rate = 1.0;

  /// The rate [_player] was last given: a player of its own starts at its
  /// default, so the one asked for at once is not a call to make.
  var _applied = 1.0;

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
  bool get _silent =>
      _awaiting.isEmpty && _writing == 0 && _queue.isEmpty && !_playing;

  /// A player for one clip, heard to the end.
  AudioPlayer _newPlayer() {
    final player = AudioPlayer();
    // Before the listener: [AudioPlayer.onPositionChanged] is the stream of the
    // updater that is current when it is read, and replacing the updater closes
    // the one before it. The bar's wave wants the position often enough to
    // move, not once a frame: the default updater asks the platform for it on
    // every frame drawn.
    player.positionUpdater = TimerPositionUpdater(
      getPosition: player.getCurrentPosition,
      interval: const Duration(milliseconds: 50),
    );
    _completes = player.onPlayerComplete.listen((_) {
      if (!identical(player, _player)) return;
      _letGo();
      unawaited(_ended());
    });
    _moves = player.onPositionChanged.listen((position) {
      if (identical(player, _player)) _moved(position);
    });
    _lastings = player.onDurationChanged.listen((length) {
      if (identical(player, _player)) _lasting(length);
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
    _applied = 1.0;
    final listening = <StreamSubscription<dynamic>>[
      ?_completes,
      ?_moves,
      ?_lastings,
    ];
    _completes = null;
    _moves = null;
    _lastings = null;
    if (played == null && listening.isEmpty) return;
    _retired = _retired.then((_) async {
      // Wrapped whole: a throw here would leave [_retired] failed, and every
      // letting go chained onto it after this one would be skipped, its player
      // never released.
      try {
        for (final subscription in listening) {
          await subscription.cancel();
        }
        await played?.dispose();
      } catch (e) {
        logFailure("voice", "a spoken clip's player was not released", e);
      }
    });
  }

  /// Everything queued is dropped and nothing is playing: the reply is over,
  /// or was cut off.
  void _clearQueue() {
    for (final clip in _queue) {
      unawaited(_discard(clip.path));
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
  ValueListenable<double> get progress => _progress.progress;

  @override
  ValueListenable<double> get loudness => _progress.loudness;

  /// One sentence is on its way. Answers the batch it belongs to, which is
  /// what the answer must name.
  int queued(String text) {
    _progress.queued(text.length);
    _awaiting.add(text.length);
    return _generation;
  }

  void generated(int generation, Uint8List audio) {
    if (!_current(generation)) return;
    final chars = _awaiting.isEmpty ? 0 : _awaiting.removeAt(0);
    _failures.spoke();
    unawaited(_enqueue(audio, chars));
  }

  /// The engine would not say that sentence, or said it in no audio at all.
  /// Named by the batch it was queued under, so one arriving after a stop is
  /// not counted against the batch that replaced it. [why] is what is said if
  /// this is the loss that makes it the engine.
  void lost(int generation, [Phrase? why]) {
    if (_current(generation)) _untaken(why);
  }

  /// One sentence will not be heard, out of [_awaiting].
  void _untaken([Phrase? why]) {
    final chars = _awaiting.isEmpty ? 0 : _awaiting.removeAt(0);
    _progress.untaken(chars);
    _report();
    _unheard(why);
  }

  /// The engine itself: nothing outstanding is coming. Left counted, the
  /// session would never say it had finished.
  void broke(Phrase message) {
    if (!usable) return;
    _failed = true;
    _awaiting.clear();
    _writing = 0;
    _clearQueue();
    _clearProgress();
    _letGo();
    unawaited(_discardPlayed());
    _signals.add(SpeechFailed(message));
  }

  /// What a sentence that will not be heard leaves: the engine gone after a run
  /// of them, or the last of what was wanted.
  void _unheard([Phrase? why]) {
    if (_closed) return;
    if (_failures.dropped()) {
      broke(why ?? Phrase((tr) => tr.model.speechPlaybackKeepsFailing));
    } else if (_silent) {
      _signals.add(const SpeechSilent());
    }
  }

  Future<void> _enqueue(Uint8List audio, int chars) async {
    final batch = _generation;
    // shortcut: named .wav because WAV is what is asked of a provider; sniff
    // the bytes if one turns out to send something else.
    final path = p.join(
      _speechDir,
      "${DateTime.now().microsecondsSinceEpoch}.wav",
    );
    _writing++;
    // The directory is deleted and remade on the way in, so a clip written
    // before that lands is one the delete takes with it.
    try {
      await _opened;
      await File(path).writeAsBytes(audio);
    } catch (e) {
      logFailure("voice", "a spoken clip was not written", e);
      if (_current(batch)) {
        _writing--;
        // The sentence stays counted until here, and is handed back with the
        // others: it is not in [_awaiting] any more.
        _progress.untaken(chars);
        _report();
        _unheard();
      }
      return;
    }
    // Stopped while the file was being written: what was made for the batch
    // before the stop is not the next one's to say.
    if (!_current(batch)) {
      await _discard(path);
      return;
    }
    _writing--;
    _queue.add((path: path, chars: chars, loudness: loudnessOf(audio)));
    if (!_playing && !_paused) await _playNext();
  }

  Future<void> _playNext() async {
    if (!usable || _advancing) return;
    _advancing = true;
    try {
      while (usable && !_paused && _queue.isNotEmpty) {
        final next = _queue.removeAt(0);
        // The file's unlink is not a thing to wait for before the next sound.
        // Read per clip, since the clip before can end while this loop is
        // still in the rate or a pause from the one before that.
        unawaited(_discardPlayed());
        final batch = _generation;
        _playing = true;
        _played = next.path;
        _chars = next.chars;
        _loudness = next.loudness;
        _position = Duration.zero;
        _length = Duration.zero;
        _report();
        try {
          await (_player ??= _newPlayer()).play(DeviceFileSource(next.path));
        } catch (_) {
          // One file the player would not take is one sentence rather than the
          // engine, and the rest of the reply is still worth hearing. A clip
          // that was stopped or disposed of mid-play is neither: the silence
          // it asked for is already the one it gets.
          _playing = false;
          if (!_current(batch)) continue;
          _progress.untaken(_chars);
          _chars = 0;
          _position = Duration.zero;
          _length = Duration.zero;
          _report();
          _letGo();
          unawaited(_discardPlayed());
          _unheard();
          continue;
        }
        // A stop or a break while the player was starting left this clip to
        // nothing: what was queued after it is this loop's to start, not a
        // [generated]'s that saw a play already under way.
        if (!_current(batch)) continue;
        final player = _player;
        if (player == null) continue;
        if (_paused) {
          // A pause that landed while the clip was starting has not reached
          // the player: it had nothing to pause yet.
          await _try(player.pause);
          // Still this clip's: paused leaves the queue for [resume], resumed
          // has it playing. A stop or a replacement while the pause was on its
          // way leaves what came after it to this loop.
          if (_current(batch)) return;
          continue;
        }
        await _applyRate(player);
        // A clip that ended while the rate was being taken left what follows
        // it to this loop; one still playing leaves the queue for its end.
        if (_playing || _paused) return;
      }
    } finally {
      _advancing = false;
    }
  }

  /// A clip was heard out: what it was a share of is behind us now.
  Future<void> _ended() async {
    if (_closed) return;
    _progress.heard(_chars);
    _chars = 0;
    _position = Duration.zero;
    _length = Duration.zero;
    // Nothing is playing between one clip and the next, so a pause landing here
    // leaves the queue to [resume] rather than a finished clip to resume.
    _playing = false;
    _report();
    if (_queue.isEmpty) {
      unawaited(_discardPlayed());
      if (_silent) _signals.add(const SpeechSilent());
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
    if (_chars > 0) {
      // Clamped to what a voice can say a character in, so a player's guess
      // at the length of a clip it has only just opened cannot skew the whole.
      final perChar = length.inMicroseconds / _chars;
      _perChar = Duration(
        microseconds: perChar.clamp(20000.0, 200000.0).round(),
      );
    }
    _report();
  }

  /// How far into the clip playing the player is, in characters of the clip.
  double get _within => _length > Duration.zero
      ? _chars * _position.inMicroseconds / _length.inMicroseconds
      : _position.inMicroseconds / _perChar.inMicroseconds;

  void _report() {
    if (_closed) return;
    final within = _within;
    final loudness = _loudness;
    final at = _chars == 0 || loudness.isEmpty
        ? null
        : (within / _chars * loudness.length).floor();
    _progress.report(
      current: _chars,
      within: within,
      loudness: at == null ? 0 : loudness[at.clamp(0, loudness.length - 1)],
    );
  }

  void _clearProgress() {
    _chars = 0;
    _position = Duration.zero;
    _length = Duration.zero;
    _progress.clear();
  }

  /// The file just played goes once its player has let it go: on Windows a file
  /// still open in the player is not one to delete.
  Future<void> _discardPlayed() async {
    final done = _played;
    _played = null;
    if (done == null) return;
    await _retired;
    await _discard(done);
  }

  @override
  Future<void> stop() async {
    if (_closed) return;
    _generation++;
    // A reply the user cut off is not a run of sentences the engine lost.
    _failures.spoke();
    _clearQueue();
    _awaiting.clear();
    _writing = 0;
    _paused = false;
    _clearProgress();
    // A clip cut off mid-teardown leaves the same mess as one that ended. Both
    // taken before the wait, so a clip started while the old player is going is
    // not the one deleted.
    _letGo();
    final retiring = _retired;
    final done = _played;
    _played = null;
    await retiring;
    if (done != null) await _discard(done);
  }

  @override
  bool get canPause => true;

  @override
  Future<void> pause() async {
    if (_paused || !usable) return;
    _paused = true;
    final player = _player;
    if (_playing && player != null) await _try(player.pause);
  }

  @override
  Future<void> resume() async {
    if (!_paused) return;
    _paused = false;
    if (!usable) return;
    final player = _player;
    if (_playing && player != null) {
      await _try(player.resume);
      await _applyRate(player);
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
    final player = _player;
    if (_playing && !_paused && player != null) return _applyRate(player);
    return true;
  }

  /// The rate the player reads at, which only a clip already playing takes: the
  /// one after it is played at [_rate] when it starts. Whether it took it.
  Future<bool> _applyRate(AudioPlayer player) async {
    final rate = _rate;
    if (_applied == rate) return true;
    try {
      await player.setPlaybackRate(rate);
      // A second rate asked for during the call, or a player let go for the
      // next clip, is not this one's to have been given.
      if (identical(player, _player)) _applied = rate;
      return true;
    } catch (e) {
      // A rate the player will not take is not a sentence lost: the caller says
      // the rest again at the rate it was asked for.
      voiceFailed("rate ${rate}x refused: $e");
      return false;
    }
  }

  /// A call the player may not be there for: a session let go between a control
  /// and the platform is not a failure worth throwing.
  Future<void> _try(Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      voiceFailed("speech player: $e");
    }
  }

  Future<void> _discard(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    // A reading given up part way leaves its files behind, and nothing else
    // ever comes back for them.
    final clips = [for (final clip in _queue) clip.path, ?_played];
    _queue.clear();
    _played = null;
    _letGo();
    await _retired;
    await Future.wait([for (final path in clips) _discard(path)]);
    _progress.dispose();
    await _signals.close();
  }
}
