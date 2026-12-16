import "dart:async";
import "dart:io";
import "dart:math" as math;

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart";
import "package:flutter_soloud/flutter_soloud.dart";
import "package:record/record.dart";

import "pcm.dart";
import "voice_strategies.dart" show openMicrophone;

/// The microphone through `record` and the speaker through SoLoud, which
/// plays samples as they are handed to it.
class DeviceLiveAudio implements LiveAudio {
  /// Null until [open].
  AudioRecorder? _recorder;
  final _player = SoLoud.instance;
  final _heard = StreamController<Uint8List>();
  final _speaking = StreamController<bool>();
  final _level = ValueNotifier(0.0);
  late final _spoken = _PlayedOut(_speaking.add);

  AudioSource? _voice;
  StreamSubscription<Uint8List>? _microphone;
  final _whole = WholeSamples();
  var _open = false;

  /// Whether the recorder is wanted, which a mute leaves running: stopping it
  /// takes the phones' echo canceller and audio focus from under the speaker.
  var _held = false;
  var _closed = false;

  /// What is queued before the speaker refuses more: far past any answer.
  static const _queue = Duration(minutes: 2);

  @override
  Stream<Uint8List> get heard => _heard.stream;

  @override
  Stream<bool> get speaking => _speaking.stream;

  @override
  ValueListenable<double> get level => _level;

  /// The phones' own, asked of the recorder. On macOS that is Apple's voice
  /// processing, which `record` reads as silence, and the other desktops
  /// have none to ask for.
  @override
  bool get cancelsEcho => Platform.isAndroid || Platform.isIOS;

  @override
  Future<void> open({bool speaker = true}) async {
    final recorder = await openMicrophone();
    if (_closed) {
      unawaited(recorder.dispose());
      throw LiveFailure.over;
    }
    _recorder = recorder;
    if (speaker && !_player.isInitialized) {
      await _player.init(
        sampleRate: LiveAudio.spokenRate,
        channels: Channels.mono,
      );
    }
    // Closed while it opened, having found nothing to let go.
    if (_closed) throw LiveFailure.over;
    if (!speaker) return;
    final voice = _voice = _player.setBufferStream(
      maxBufferSizeDuration: _queue,
      // Each sample is let go once played: a conversation has no end to
      // keep them until.
      bufferingType: BufferingType.released,
      bufferingTimeNeeds: 0.1,
      sampleRate: LiveAudio.spokenRate,
      channels: Channels.mono,
      format: BufferType.s16le,
    );
    _player.play(voice);
  }

  @override
  void play(Uint8List samples) {
    final voice = _voice;
    if (_closed || voice == null || samples.isEmpty) return;
    try {
      _player.addAudioDataStream(voice, samples);
    } catch (e) {
      return logFailure("voice", "a live voice was not played", e);
    }
    _spoken.add(samples.length);
  }

  @override
  void hush() {
    final voice = _voice;
    if (_closed || voice == null || !_spoken.playing) return;
    try {
      _player.resetBufferStream(voice);
    } catch (e) {
      logFailure("voice", "a live voice was not stopped", e);
    }
    _spoken.stop();
  }

  @override
  void setMicrophone(bool on) {
    if (_closed || on == _open) return;
    _open = on;
    if (!on) {
      _level.value = 0;
      return;
    }
    _held = true;
    unawaited(_settle());
  }

  @override
  void releaseMicrophone() {
    setMicrophone(false);
    _held = false;
    unawaited(_settle());
  }

  /// Brings the recorder to what was asked for last, one change after
  /// another: it takes a moment to open, and a second start inside that
  /// moment is a second recording.
  Future<void> _settle() => _settling = _settling.then((_) async {
    final wanted = _held && !_closed;
    if (wanted == (_microphone != null)) return;
    await (wanted ? _listen() : _shut());
  });

  Future<void> _settling = Future.value();

  Future<void> _listen() async {
    final recorder = _recorder;
    if (recorder == null) return;
    try {
      final stream = await recorder.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: LiveAudio.heardRate,
          numChannels: 1,
          echoCancel: cancelsEcho,
          noiseSuppress: true,
        ),
      );
      _whole.reset();
      _microphone = stream.listen(_onHeard, onError: _lost);
    } catch (e) {
      _lost(e);
    }
  }

  void _lost(Object e) {
    logFailure("voice", "the microphone was lost", e);
    if (_closed) return;
    _heard.addError(e);
  }

  Future<void> _shut() async {
    await _microphone?.cancel();
    _microphone = null;
    try {
      await _recorder?.stop();
    } catch (e) {
      logFailure("voice", "the microphone did not close", e);
    }
  }

  /// Passed on in whole samples, which a chunk does not have to end on, with
  /// how loud they were.
  void _onHeard(Uint8List chunk) {
    // Cut even while it is muted: the next chunk follows on from this one.
    final samples = _whole.of(chunk);
    if (_closed || !_open || samples.isEmpty) return;
    _level.value = _loudness(samples);
    _heard.add(samples);
  }

  static double _loudness(Uint8List samples) {
    final data = ByteData.sublistView(samples);
    var square = 0.0;
    for (var at = 0; at < data.lengthInBytes; at += 2) {
      final sample = data.getInt16(at, Endian.little) / 32768;
      square += sample * sample;
    }
    final rms = math.sqrt(square / (data.lengthInBytes / 2));
    return speechLevel(rms);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _spoken.stop();
    _level.value = 0;
    // The microphone first: it is what the user sees still open.
    await _settle();
    await _recorder?.dispose();
    try {
      if (_voice case final voice?) await _player.disposeSource(voice);
    } catch (e) {
      logFailure("voice", "a live voice did not close cleanly", e);
    }
    unawaited(_heard.close());
    unawaited(_speaking.close());
  }
}

/// Whether what was handed to the speaker is still playing, by the clock:
/// the speaker itself does not say. [_changed] hears it start and stop.
class _PlayedOut {
  _PlayedOut(this._changed);

  final void Function(bool playing) _changed;
  DateTime _until = DateTime.now();
  Timer? _done;

  /// Past the end, for what the speaker holds back before it starts.
  static const _tail = Duration(milliseconds: 250);

  bool get playing => _done != null;

  /// [bytes] more of samples were queued.
  void add(int bytes) {
    if (!playing) _changed(true);
    final now = DateTime.now();
    final from = _until.isAfter(now) ? _until : now;
    _until = from.add(
      Duration(
        microseconds:
            bytes ~/ 2 * Duration.microsecondsPerSecond ~/ LiveAudio.spokenRate,
      ),
    );
    _done?.cancel();
    _done = Timer(_until.difference(now) + _tail, stop);
  }

  void stop() {
    if (!playing) return;
    _done?.cancel();
    _done = null;
    _until = DateTime.now();
    _changed(false);
  }
}

/// How loud the microphone is drawn for a linear [amplitude], which speech
/// sits low in. Rounded, so a quiet room repaints nothing.
double speechLevel(double amplitude) =>
    ((amplitude * 4).clamp(0.0, 1.0) * 100).round() / 100;
