import "dart:typed_data";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/wav.dart";
import "package:flutter/services.dart";

import "pcm.dart";
import "remote_speaker.dart";

/// The voice models MLX runs on iOS, over the channel `MlxChannel.swift`
/// answers for the text models too. A model is loaded for as long as the half
/// that uses it lives: an iPhone ends an app for memory held, so nothing stays
/// resident between voice sessions.
class MlxVoiceModels {
  MlxVoiceModels({
    required this._available,
    this._channel = const MethodChannel("agent_chat/mlx"),
  });

  /// The handshake's `mlx`: whether this build and device load MLX at all.
  final Future<bool> Function() _available;
  final MethodChannel _channel;

  Future<bool> available() => _available();

  /// mlx-audio's loader for each engine, named rather than read off the
  /// checkpoint's `model_type`, which it may not know.
  static const _loaders = {
    VoiceEngine.mlxWhisper: "whisper",
    VoiceEngine.mlxPocket: "pocket_tts",
  };

  /// Loads [model] from [directory], held to its [VoiceModel.memory]. Throws
  /// a [LiveFailure] naming the model where MLX refused it.
  Future<void> load(VoiceModel model, String directory) async {
    try {
      await _channel.invokeMethod<void>("voiceLoad", {
        "model": model.id,
        "kind": model is RecognitionModel ? "recognizer" : "synthesizer",
        "type": _loaders[model.engine],
        "directory": directory,
        "budget": model.memory,
      });
    } on PlatformException catch (e) {
      logFailure("voice", "MLX would not load ${model.id}", e.message);
      throw LiveFailure(
        Phrase(
          (tr) => tr.model.nameCouldNotLoad(
            name: model.name,
            error: e.message ?? e.code,
          ),
        ),
      );
    }
  }

  /// Logged rather than thrown: it runs as a session ends, with nobody left
  /// to tell.
  Future<void> evict(VoiceModel model) async {
    try {
      await _channel.invokeMethod<void>("voiceEvict", {"model": model.id});
    } catch (e) {
      logFailure("voice", "MLX would not unload ${model.id}", e);
    }
  }

  /// What [wav] says, a Silero segment at [sampleRate].
  Future<String> transcribe(
    VoiceModel model,
    Uint8List wav,
    String? language,
  ) async {
    final samples = Pcm16Reader().read(samplesOf(wav));
    final text = await _channel.invokeMethod<String>("transcribe", {
      "model": model.id,
      "samples": samples,
      "rate": sampleRate,
      "language": ?language,
    });
    return text ?? "";
  }

  /// [text] spoken, as WAV for [RemoteSpeaker] to play.
  Future<Uint8List> synthesize(VoiceModel model, String text) async {
    final answer = await _channel.invokeMapMethod<String, Object?>(
      "synthesize",
      {"model": model.id, "text": text},
    );
    if (answer case {
      "samples": final Float32List samples,
      "rate": final int rate,
    }) {
      return wavOf(samples, rate);
    }
    logFailure("voice", "MLX answered ${model.id} with no audio");
    return Uint8List(0);
  }
}

/// An MLX voice speaking each sentence, played like a provider's; its model
/// is unloaded when it is done with.
class MlxSpeaker extends RemoteSpeaker {
  MlxSpeaker(this._models, this._model)
    : super((text) => _models.synthesize(_model, text));

  final MlxVoiceModels _models;
  final SpeechModel _model;
  var _released = false;

  /// Evicts once: a second would take another session's hold on the model.
  @override
  Future<void> dispose() async {
    if (_released) return;
    _released = true;
    try {
      await super.dispose();
    } finally {
      await _models.evict(_model);
    }
  }
}
