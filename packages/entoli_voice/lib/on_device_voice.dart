import "dart:async";
import "dart:io";
import "dart:math" as math;

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:path/path.dart" as p;
import "package:record/record.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/loudness.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_tinyasr/entoli_tinyasr.dart" show TinyAsrLibrary;

import "ios_audio_session.dart";
import "mlx_voice.dart";
import "pcm.dart";
import "remote_speaker.dart";
import "sherpa_workers.dart";
import "tinyasr_voice.dart";
import "voice_strategies.dart";

/// Every voice worker, for the model host to start by name.
const voiceWorkers = [listenWorker, speakWorker, tinyAsrWorker];

/// Listening and speaking through downloaded models, each engine in a worker
/// of its own (`sherpa_workers.dart`, `tinyasr_voice.dart`): the desktops'
/// answer, and the fallback on an Android whose system recognizer cannot be
/// used. See "Hearing and speaking" in AGENTS.md for the two-worker design.
class OnDeviceVoice extends Voice {
  OnDeviceVoice(
    this._store,
    this._cacheDir,
    this._process, {
    this._locateTinyAsr = TinyAsrLibrary.locate,
    this._mlx,
  });

  final VoiceModelStore _store;

  /// iOS's MLX voice models; null on a platform that has none.
  final MlxVoiceModels? _mlx;

  /// Where the library is, without loading it: the worker opens it and says
  /// why where it will not. Injected so a test does not depend on
  /// `ENTOLI_TINYASR_LIB` in its shell.
  final Future<String?> Function() _locateTinyAsr;

  /// Where the two workers run: the model host on macOS, this process
  /// elsewhere.
  final ModelProcess _process;

  /// Where the Silero model is unpacked to. The bundled asset cannot be given
  /// to sherpa as bytes: every model it takes, it takes as a path.
  final String _cacheDir;

  static const _vadAsset =
      "packages/entoli_voice/assets/models/silero_vad.onnx";

  /// Asked at startup, so the Silero copy starts here too: the first listen
  /// would otherwise wait on it.
  @override
  Future<Set<VoiceEngine>> engines() async {
    unawaited(warmUp());
    return {
      ...sherpaEngines,
      if (await _locateTinyAsr() != null) VoiceEngine.tinyasr,
      if (await _mlx?.available() ?? false) ...mlxEngines,
    };
  }

  @override
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  }) async => composeSession(
    hearing == null ? null : await listener(hearing, language: language),
    switch (speaking) {
      null => Future.value(),
      SpeakOnDevice(:final model) => downloadedSpeaker(model, speaker),
      SpeakThrough(:final synthesize) => Future.value(
        RemoteSpeaker(synthesize),
      ),
    },
  );

  /// The listening half for a downloaded model or a provider's;
  /// `AndroidVoice` uses it too. The model's engine picks the worker, the same
  /// engines [engines] reports; a provider's model listens through sherpa's
  /// microphone and Silero, with each utterance sent away whole. Everything
  /// that can refuse runs before the worker is spawned, which would otherwise
  /// load a hundred megabytes only to free them.
  Future<WorkerListener> listener(Hearing hearing, {String? language}) async {
    if (hearing case HearOnDevice(
      :final model,
    ) when mlxEngines.contains(model.engine)) {
      return _mlxListener(model);
    }
    final (kind, arguments) = switch (hearing) {
      HearOnDevice(:final model) => switch (model.engine) {
        VoiceEngine.tinyasr => (
          tinyAsrWorker,
          await _tinyAsrArguments(model, language),
        ),
        final engine when sherpaEngines.contains(engine) => (
          listenWorker,
          await _sherpaArguments(model),
        ),
        final engine => throw StateError("No on-device worker runs $engine."),
      },
      HearThrough() => (listenWorker, [await _vadPath()]),
    };
    final recorder = await openMicrophone();
    final worker = await _process.spawn(kind, arguments);
    return WorkerListener(
      recorder,
      worker,
      transcribe: hearing is HearThrough ? hearing.transcribe : null,
    );
  }

  /// Silero cuts the utterances, as for a provider's model, and MLX hears
  /// each one. The model is loaded last, after everything that can refuse,
  /// and unloaded with the listener. Whisper detects the language, as
  /// sherpa's does: settings offer no field for it, so a language saved for
  /// another engine is not forced on it.
  Future<WorkerListener> _mlxListener(RecognitionModel model) async {
    final mlx =
        _mlx ?? (throw StateError("No on-device worker runs ${model.engine}."));
    final dir = await _directoryOf(model);
    final vad = await _vadPath();
    final recorder = await openMicrophone();
    try {
      await mlx.load(model, dir);
    } catch (_) {
      await recorder.dispose();
      rethrow;
    }
    try {
      final worker = await _process.spawn(listenWorker, [vad]);
      return WorkerListener(
        recorder,
        worker,
        transcribe: (wav) => mlx.transcribe(model, wav),
        release: () => mlx.evict(model),
      );
    } catch (_) {
      await recorder.dispose();
      await mlx.evict(model);
      rethrow;
    }
  }

  Future<List<Object?>> _sherpaArguments(RecognitionModel model) async {
    final dir = await _directoryOf(model);
    return [await _vadPath(), model.toJson(), dir];
  }

  /// The worker's arguments for the TinyASR packs the served model is built
  /// over, or a pack itself where a record named one. Only packs whose
  /// directory is whole are handed over; tinylid is the model's own file in
  /// its directory, shared by every pack.
  Future<List<Object?>> _tinyAsrArguments(
    RecognitionModel model,
    String? language,
  ) async {
    final library = await _locateTinyAsr();
    if (library == null) {
      throw LiveFailure(
        Phrase((tr) => tr.model.tinyAsrNotInThisBuild(name: model.name)),
      );
    }
    final packs = switch (model) {
      TinyAsrModel(:final packs) => packs,
      TinyAsrPack() => [model],
      _ => const <TinyAsrPack>[],
    };
    final found = await Future.wait([
      for (final pack in packs) _store.directoryOf(pack),
      _store.directoryOf(tinyAsrLid),
    ]);
    final entries = [
      for (final (i, pack) in packs.indexed)
        if (found[i] case final dir?) [pack.pack, p.join(dir, pack.file)],
    ];
    if (entries.isEmpty) {
      throw LiveFailure(
        Phrase((tr) => tr.model.nameIsNotDownloaded(name: model.name)),
      );
    }
    final lid = switch (found.last) {
      final dir? => p.join(dir, TinyAsrModel.lidFile),
      _ => null,
    };
    return [
      library,
      entries,
      await _vadPath(),
      language,
      Platform.localeName,
      lid,
    ];
  }

  Future<String> _directoryOf(VoiceModel model) async =>
      await _store.directoryOf(model) ??
      (throw LiveFailure(
        Phrase((tr) => tr.model.nameIsNotDownloaded(name: model.name)),
      ));

  /// The speaking half for one downloaded speech model: MLX's where its
  /// engine is, sherpa's otherwise. `AndroidVoice` uses it too.
  Future<Speaker> downloadedSpeaker(SpeechModel speech, int speaker) async {
    if (mlxEngines.contains(speech.engine)) {
      final mlx =
          _mlx ??
          (throw StateError("No on-device worker runs ${speech.engine}."));
      await mlx.load(speech, await _directoryOf(speech));
      return MlxSpeaker(mlx, speech);
    }
    final worker = await _process.spawn(speakWorker, [
      speech.toJson(),
      await _directoryOf(speech),
      speaker,
    ]);
    return SherpaSpeaker(worker);
  }

  /// The Silero copy, ahead of a listen; a failure is logged, not thrown.
  @visibleForTesting
  Future<void> warmUp() => _vadPath().then<void>(
    (_) {},
    onError: (Object e) =>
        logFailure("voice", "could not copy the Silero model", e),
  );

  /// The Silero model on disk, copied out of the bundle the first time. Named
  /// for its graph: a v4 copy an older build left under the plain name is one
  /// TinyASR refuses.
  ///
  /// A failed copy is not kept, so the next listen tries again.
  Future<String> _vadPath() =>
      _vad ??= _copyVad().catchError((Object e, StackTrace s) {
        _vad = null;
        Error.throwWithStackTrace(e, s);
      });
  Future<String>? _vad;

  /// Written beside and renamed into place, so a copy cut short is never
  /// taken for the model; the part is this process's own, since two
  /// instances can share the cache and both copy at startup.
  Future<String> _copyVad() async {
    final path = p.join(_cacheDir, "silero_vad_v5.onnx");
    final file = File(path);
    if (!file.existsSync()) {
      final data = await rootBundle.load(_vadAsset);
      await file.parent.create(recursive: true);
      final part = File("$path.$pid.part");
      // A bundle's ByteData can be a view into a larger buffer.
      await part.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await part.rename(path);
      try {
        final v4 = File(p.join(_cacheDir, "silero_vad.onnx"));
        if (v4.existsSync()) await v4.delete();
      } catch (e) {
        logFailure("voice", "could not delete the old Silero model", e);
      }
    }
    return path;
  }
}

/// A microphone feeding a listening worker one 32 ms window at a time:
/// sherpa's (Silero and an offline recognizer) or TinyASR's. A VAD says
/// whether it is a voice, not whose, so this feeds the gate one [decibels]
/// reading per window.
class WorkerListener extends MicrophoneListener {
  WorkerListener(
    this._recorder,
    this._worker, {
    this._transcribe,
    this._release,
  }) : super(LoudnessGate()) {
    // An error is the worker ended under it — its process gone, or it never
    // started — which is a listener as broken as one whose model would not
    // load.
    _worker.messages.listen(
      _fromWorker,
      onError: (Object e) => fail(LiveFailure.wordsOf(e)),
    );
  }

  final AudioRecorder _recorder;
  final Worker _worker;

  /// Where the worker holds no recognizer and sends utterances back whole.
  final Transcribe? _transcribe;

  /// What else the listener holds, let go when it is: an MLX recognizer.
  final Future<void> Function()? _release;

  /// The last utterance sent off, so the next waits for it: one at a time is
  /// what keeps them in the order they were said.
  Future<void> _sent = Future.value();

  /// Flushes the worker has not answered. Only the last one's answer is the end
  /// of what was said: the microphone may have been reopened in between.
  int _flushes = 0;

  StreamSubscription<Uint8List>? _mic;

  /// Whole VAD windows only: what the microphone hands over is however much it
  /// had, and the detector wants 512 samples at a time.
  final _window = Float32List(_windowSize);
  var _filled = 0;
  var _square = 0.0;

  final _pcm = Pcm16Reader();

  /// The inherited [listening] is what the early return compares against rather
  /// than `_mic`: a shut arriving while an open is still in flight would
  /// otherwise find `_mic` null and leave a recorder running for the session.
  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    if (closed || on == listening) return;
    asked(on);
    if (!on) {
      // The detector is holding whatever has not fallen silent yet, and no more
      // audio is coming to end it.
      if (finish) {
        _flushes++;
        _worker.send(["flush"]);
      }
      await _mic?.cancel();
      _mic = null;
      await _recorder.stop();
      _filled = 0;
      _square = 0;
      return;
    }
    try {
      final stream = await _recorder.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: sampleRate,
          numChannels: 1,
          // The reply comes out of the same device the microphone is on, so
          // this is belt and braces. Not on macOS: there it is Apple's voice
          // processing, whose input is several channels that `record` converts
          // to mono as pure silence.
          echoCancel: !Platform.isMacOS,
          noiseSuppress: true,
          iosConfig: IosAudioSession.recordConfig,
        ),
      );
      // Shut while this was opening, a mute inside the platform's own latency:
      // what was asked for last wins.
      if (closed || !listening) {
        await _recorder.stop();
        return;
      }
      _mic = stream.listen(
        _onAudio,
        onError: (Object e) => fail(LiveFailure.wordsOf(e)),
      );
    } catch (e) {
      fail(LiveFailure.wordsOf(e));
    }
  }

  void _onAudio(Uint8List bytes) {
    if (closed) return;
    for (final value in _pcm.read(bytes)) {
      _square += value * value;
      _window[_filled++] = value;
      if (_filled < _windowSize) continue;
      _worker.send(["audio", _window]);
      // Per window rather than per chunk, so a reading is always the same
      // length of time: how much audio the platform hands over at once is its
      // own business.
      measured(decibels(math.sqrt(_square / _windowSize)));
      _filled = 0;
      _square = 0;
    }
  }

  void _fromWorker(Object? message) {
    switch (message) {
      case ["heard", final String text]:
        heard(text);
      case ["segment", final Uint8List wav]:
        _send(wav);
      case ["flushed"]:
        _flushes--;
        // Behind whatever is still with the provider.
        _sent = _sent.then((_) {
          if (_flushes == 0) heardOut();
        });
      case ["failed", final String message]:
        fail(Verbatim(message));
    }
  }

  /// Only a worker spawned with no model sends segments, and only for a
  /// listener given [_transcribe].
  void _send(Uint8List wav) {
    if (closed) return;
    // Judged now, against the room it was said in: by the time the provider
    // answers, more of the room has been measured. Refused here, a sentence
    // the gate would drop is not paid for.
    if (!gate.spoken()) {
      return voiceFailed("utterance refused: too quiet for this room");
    }
    _sent = _sent.then((_) async {
      if (closed) return;
      try {
        heard(await _transcribe!(wav), judged: true);
      } catch (e) {
        fail(Phrase((tr) => tr.model.transcriptionFailedWhy(error: "$e")));
      }
    });
  }

  @override
  Future<void> dispose() async {
    // Once: a second release would take another session's hold on the model.
    if (closed) return;
    closed = true;
    try {
      await _mic?.cancel();
      await _recorder.stop();
      await _recorder.dispose();
    } catch (e) {
      logFailure("voice", "the microphone would not close", e);
    }
    _worker.close();
    disposeParts();
    // Behind the last utterance, which may still be with the model, but
    // without holding up the hang-up: the speaker is disposed after this.
    if (_release case final release?) {
      unawaited(_sent.whenComplete(release).catchError((_) {}));
    }
  }

  /// Silero's window, and so the size of every frame handed to the worker.
  static const _windowSize = 512;
}
