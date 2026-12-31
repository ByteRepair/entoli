import "dart:isolate";

import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;
import "package:sherpa_onnx/sherpa_onnx.dart" as sherpa;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/wav.dart";

import "pcm.dart";
import "played_speaker.dart";

/// The sherpa speaking half: an offline TTS in one worker isolate, its
/// samples played by [PlayingSpeaker].
class SherpaSpeaker extends PlayingSpeaker {
  SherpaSpeaker(this._worker) {
    // The worker ended under it: its process gone, or it never started.
    _worker.messages.listen(
      _fromWorker,
      onError: (Object e) => broke(LiveFailure.wordsOf(e)),
    );
  }

  final Worker _worker;

  @override
  Future<void> speak(String text) async {
    if (!usable || text.trim().isEmpty) return;
    _worker.send(["speak", queued(text), text]);
  }

  void _fromWorker(Object? message) {
    switch (message) {
      case ["audio", final int generation, final Uint8List wav]:
        generated(generation, wav);
      case ["dropped", final int generation]:
        lost(generation);
      // The model would not load.
      case ["failed", final String message]:
        broke(Verbatim(message));
    }
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    _worker.close();
  }
}

/// The listening half: voice activity, then the words. With no model, each
/// utterance is sent back as samples for a provider to transcribe. Its argument
/// is Silero's path, then the recognition model's record and directory. The
/// record rather than an id, since a model the catalog dropped has only that.
const listenWorker = WorkerKind("sherpa-listen", _listenWorker);

/// The speaking half: a speech model's record, its directory and the speaker.
const speakWorker = WorkerKind("sherpa-speak", _speakWorker);

void _listenWorker((SendPort, List<Object?>) init) async {
  final (reply, argument) = init;
  final vadPath = argument[0] as String;
  final model = switch (argument) {
    [_, final Map<Object?, Object?> json, final String dir] => (
      VoiceModel.fromJson(json.cast()) as RecognitionModel,
      dir,
    ),
    _ => null,
  };
  final port = ReceivePort();
  reply.send(port.sendPort);

  sherpa.VoiceActivityDetector? vad;
  sherpa.OfflineRecognizer? recognizer;
  try {
    sherpa.initBindings();
    // Before the detector, so a model that will not load leaves it null and
    // the loop below idle.
    if (model case (final model, final dir)) {
      recognizer = sherpa.OfflineRecognizer(_recognizerConfig(model, dir));
    }
    vad = sherpa.VoiceActivityDetector(
      config: sherpa.VadModelConfig(
        sileroVad: sherpa.SileroVadModelConfig(
          model: vadPath,
          minSilenceDuration: 0.4,
        ),
        sampleRate: sampleRate,
        debug: false,
      ),
      bufferSizeInSeconds: 30,
    );
  } catch (e) {
    reply.send(["failed", "$e"]);
  }

  void drain(
    sherpa.VoiceActivityDetector vad,
    sherpa.OfflineRecognizer? engine,
  ) {
    while (!vad.isEmpty()) {
      final segment = vad.front();
      vad.pop();
      if (engine == null) {
        reply.send(["segment", wavOf(segment.samples, sampleRate)]);
        continue;
      }
      final stream = engine.createStream();
      stream.acceptWaveform(samples: segment.samples, sampleRate: sampleRate);
      engine.decode(stream);
      final text = engine.getResult(stream).text.trim();
      stream.free();
      // A cough is a speech segment to a detector and nothing to a
      // conversation.
      if (text.isNotEmpty) reply.send(["heard", text]);
    }
  }

  await for (final message in port) {
    if (message case ["close"]) break;
    if (vad == null) continue;
    if (message case ["audio", final Float32List frame]) {
      vad.acceptWaveform(frame);
      drain(vad, recognizer);
    }
    // No more audio is coming to end the segment the detector is holding, so it
    // is ended here.
    else if (message case ["flush"]) {
      vad.flush();
      drain(vad, recognizer);
      reply.send(["flushed"]);
    }
  }
  vad?.free();
  recognizer?.free();
  port.close();
  reply.send(["closed"]);
}

/// One sentence per message, and the samples straight back.
void _speakWorker((SendPort, List<Object?>) init) async {
  final (reply, argument) = init;
  final model =
      VoiceModel.fromJson((argument[0]! as Map).cast()) as SpeechModel;
  final dir = argument[1] as String;
  final speaker = argument[2] as int;
  final port = ReceivePort();
  reply.send(port.sendPort);

  sherpa.OfflineTts? tts;
  try {
    sherpa.initBindings();
    tts = sherpa.OfflineTts(_ttsConfig(model, dir));
  } catch (e) {
    reply.send(["failed", "$e"]);
  }

  await for (final message in port) {
    if (message case ["close"]) break;
    if (tts == null) continue;
    if (message case ["speak", final int generation, final String text]) {
      try {
        final audio = tts.generate(text: text, sid: speaker);
        // Always answered, even with nothing to say: the other side counts what
        // it handed over, and a sentence that came back as no samples left the
        // count standing — so silence was never reported and the microphone
        // never opened again.
        if (audio.samples.isEmpty) {
          reply.send(["dropped", generation]);
        } else {
          // Encoded here rather than on the UI isolate.
          reply.send([
            "audio",
            generation,
            wavOf(audio.samples, audio.sampleRate),
          ]);
        }
      } catch (_) {
        // One sentence this voice will not say, rather than a voice that has
        // stopped working. Which of the two it is, is the count's to decide.
        reply.send(["dropped", generation]);
      }
    }
  }
  tts?.free();
  port.close();
  reply.send(["closed"]);
}

String _at(String dir, String? name) => name == null ? "" : p.join(dir, name);

sherpa.OfflineRecognizerConfig _recognizerConfig(
  RecognitionModel model,
  String dir,
) {
  final whisper = model.engine == VoiceEngine.whisper
      ? sherpa.OfflineWhisperModelConfig(
          encoder: _at(dir, model.encoder),
          decoder: _at(dir, model.decoder),
        )
      : const sherpa.OfflineWhisperModelConfig();
  final moonshine = model.engine == VoiceEngine.moonshine
      ? sherpa.OfflineMoonshineModelConfig(
          preprocessor: _at(dir, model.preprocessor),
          encoder: _at(dir, model.encoder),
          uncachedDecoder: _at(dir, model.uncachedDecoder),
          cachedDecoder: _at(dir, model.cachedDecoder),
        )
      : const sherpa.OfflineMoonshineModelConfig();
  final senseVoice = model.engine == VoiceEngine.senseVoice
      ? sherpa.OfflineSenseVoiceModelConfig(
          model: _at(dir, model.model),
          useInverseTextNormalization: true,
        )
      : const sherpa.OfflineSenseVoiceModelConfig();

  return sherpa.OfflineRecognizerConfig(
    model: sherpa.OfflineModelConfig(
      whisper: whisper,
      moonshine: moonshine,
      senseVoice: senseVoice,
      tokens: _at(dir, model.tokens),
      numThreads: 2,
      debug: false,
    ),
  );
}

sherpa.OfflineTtsConfig _ttsConfig(SpeechModel model, String dir) {
  final lexicon = model.lexicons.map((name) => p.join(dir, name)).join(",");
  return sherpa.OfflineTtsConfig(
    model: sherpa.OfflineTtsModelConfig(
      vits: model.engine == VoiceEngine.vits
          ? sherpa.OfflineTtsVitsModelConfig(
              model: p.join(dir, model.model),
              tokens: p.join(dir, model.tokens),
              lexicon: lexicon,
            )
          : const sherpa.OfflineTtsVitsModelConfig(),
      kokoro: model.engine == VoiceEngine.kokoro
          ? sherpa.OfflineTtsKokoroModelConfig(
              model: p.join(dir, model.model),
              voices: _at(dir, model.voices),
              tokens: p.join(dir, model.tokens),
              lexicon: lexicon,
            )
          : const sherpa.OfflineTtsKokoroModelConfig(),
      kitten: model.engine == VoiceEngine.kitten
          ? sherpa.OfflineTtsKittenModelConfig(
              model: p.join(dir, model.model),
              voices: _at(dir, model.voices),
              tokens: p.join(dir, model.tokens),
              lexicon: lexicon,
            )
          : const sherpa.OfflineTtsKittenModelConfig(),
      numThreads: 2,
      debug: false,
    ),
    // One sentence at a time is what it is already given: the splitting is the
    // controller's, so that the first thing said starts before the reply ends.
    maxNumSentences: 1,
    ruleFsts: p.join(dir, model.rules),
  );
}
