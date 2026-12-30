import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:audioplayers/audioplayers.dart";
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
abstract class PlayingSpeaker implements Speaker {
  PlayingSpeaker() {
    unawaited(_opened);
  }

  /// The player holding the clip playing now, made for that clip and let go
  /// when it ends: see [_letGo].
  AudioPlayer? _player;

  /// Each letting go waits for the one before, so one future covers the lot.
  Future<void> _retired = Future<void>.value();

  final _signals = StreamController<SpeechSignal>();

  /// Generated audio waiting its turn, and what is playing now. Speech is
  /// generated a sentence ahead of being heard, so there is always a queue.
  final _queue = <String>[];
  var _playing = false;

  /// The file being played, kept until something else is. `play` returns when
  /// playback *starts*, so deleting it there deleted a file still being read.
  String? _played;

  /// Bumped by [stop]. Audio generated before it is dropped rather than played
  /// into a silence the user asked for.
  var _generation = 0;
  int get generation => _generation;

  var _pending = 0;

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

  /// One sentence is on its way. Answers the batch it belongs to, which is
  /// what the answer must name.
  int queued() {
    _pending++;
    return _generation;
  }

  void generated(int generation, Uint8List audio) {
    if (!_current(generation)) return;
    _pending--;
    _failures.spoke();
    unawaited(_enqueue(generation, audio));
  }

  /// The engine would not say that sentence, or said it in no audio at all.
  /// Named by the batch it was queued under, so one arriving after a stop is
  /// not counted against the batch that replaced it. [why] is what is said if
  /// this is the loss that makes it the engine.
  void lost(int generation, [Phrase? why]) {
    if (!_current(generation)) return;
    _dropped(why);
  }

  /// The engine itself: nothing outstanding is coming. Left counted, the
  /// session would never say it had finished.
  void broke(Phrase message) {
    if (!usable) return;
    _failed = true;
    _pending = 0;
    _clearQueue();
    _letGo();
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

  Future<void> _enqueue(int batch, Uint8List audio) async {
    // shortcut: named .wav because WAV is what is asked of a provider; sniff
    // the bytes if one turns out to send something else.
    final path = p.join(
      _speechDir,
      "${DateTime.now().microsecondsSinceEpoch}.wav",
    );
    // The directory is deleted and remade on the way in, so a clip written
    // before that lands is one the delete takes with it.
    try {
      await _opened;
      await File(path).writeAsBytes(audio);
    } catch (e) {
      logFailure("voice", "a spoken clip was not written", e);
      if (_current(batch)) _dropped();
      return;
    }
    if (!_current(batch)) {
      await _discard(path);
      return;
    }
    _queue.add(path);
    if (!_playing) await _playNext();
  }

  Future<void> _playNext() async {
    if (!usable) return;
    await _discardPlayed();
    if (!usable) return;
    if (_queue.isEmpty) {
      if (_playing) {
        _playing = false;
        if (_pending == 0) _signals.add(const SpeechSilent());
      }
      return;
    }
    final next = _queue.removeAt(0);
    _playing = true;
    _played = next;
    final batch = _generation;
    try {
      await (_player ??= _newPlayer()).play(DeviceFileSource(next));
    } catch (_) {
      // One file the player would not take is one sentence rather than the
      // engine, and the rest of the reply is still worth hearing. A clip that
      // was stopped or disposed of mid-play is neither: the silence it asked
      // for is already the one it gets.
      _playing = false;
      if (!_current(batch)) return;
      _letGo();
      _dropped();
      if (!_failed) await _playNext();
    }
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
    _clearQueue();
    // A clip cut off mid-teardown leaves the same mess as one that ended.
    _letGo();
    await _retired;
    await _discardPlayed();
  }

  Future<void> _discard(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    _letGo();
    await _retired;
    await _signals.close();
  }
}
