import "dart:typed_data";

import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/wav.dart";
import "package:entoli_voice/mlx_voice.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel("agent_chat/mlx");
  final mlx = MlxVoiceModels(available: () async => true);
  final whisper = recognitionModels.whereType<MlxRecognitionModel>().first;
  final phonon = speechModels.whereType<MlxSpeechModel>().first;
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function(MethodCall call) handler) =>
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return handler(call);
      });

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test("a model is loaded by kind, held to its memory", () async {
    answer((_) async => null);
    await mlx.load(whisper, "/models/stt/w");
    await mlx.load(phonon, "/models/tts/p");
    expect(calls.map((c) => c.arguments), [
      {
        "model": whisper.id,
        "kind": "recognizer",
        "type": "whisper",
        "directory": "/models/stt/w",
        "budget": whisper.memory,
      },
      {
        "model": phonon.id,
        "kind": "synthesizer",
        "type": "pocket_tts",
        "directory": "/models/tts/p",
        "budget": phonon.memory,
      },
    ]);
  });

  test("a load MLX refuses is a failure naming the model", () async {
    answer((_) async => throw PlatformException(code: "load", message: "oom"));
    await expectLater(
      mlx.load(whisper, "/d"),
      throwsA(
        isA<LiveFailure>().having(
          (f) => f.message.english,
          "message",
          allOf(contains(whisper.name), contains("oom")),
        ),
      ),
    );
  });

  test("an utterance goes over as float samples, not its WAV", () async {
    answer((_) async => "hello");
    final pcm = Uint8List.fromList([0x00, 0x40, 0x00, 0xC0]);
    final text = await mlx.transcribe(whisper, wavOfPcm16(pcm, 16000), "en-GB");
    expect(text, "hello");
    final args = calls.single.arguments as Map;
    expect(args["samples"], Float32List.fromList([0.5, -0.5]));
    expect(args["rate"], 16000);
    expect(args["language"], "en-GB");
  });

  test("speech comes back as WAV at the model's rate", () async {
    answer(
      (_) async => {
        "samples": Float32List.fromList([0, 0.5]),
        "rate": 24000,
      },
    );
    final wav = await mlx.synthesize(phonon, "Hi.");
    expect(String.fromCharCodes(wav, 0, 4), "RIFF");
    expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 24000);
  });

  test("an unload that fails is logged, not thrown", () async {
    answer((_) async => throw PlatformException(code: "gone"));
    await mlx.evict(whisper);
  });
}
