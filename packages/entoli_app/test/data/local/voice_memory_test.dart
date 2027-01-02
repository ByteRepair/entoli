import "package:entoli_app/data/local/local_engine.dart";
import "package:entoli_app/data/local/voice_memory.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/local_model_store.dart";
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";

const _mb = 1024 * 1024;

class _Phone extends NoLocalEngine {
  _Phone(int budget, {List<DownloadedModel> loaded = const []})
    : _budget = ModelBudget(budget),
      store = FakeLocalModelStore(models: loaded),
      running = ValueNotifier([
        for (final m in loaded)
          LocalLlmState(modelId: m.id, phase: LocalLlmPhase.ready),
      ]);

  final ModelBudget _budget;

  @override
  ModelBudget get budget => _budget;

  @override
  final LocalModelStore store;

  @override
  final ValueNotifier<List<LocalLlmState>> running;
}

RecognitionModel _hears(int bytes) => RecognitionModel(
  id: "whisper-test",
  name: "Whisper test",
  engine: VoiceEngine.whisper,
  multilingual: true,
  downloads: [VoiceFile(url: "https://example.com/w", bytes: bytes)],
  tokens: "tokens.txt",
);

SpeechModel _speaks(int bytes) => SpeechModel(
  id: "kokoro-test",
  name: "Kokoro test",
  engine: VoiceEngine.kokoro,
  multilingual: false,
  downloads: [VoiceFile(url: "https://example.com/k", bytes: bytes)],
  model: "model.onnx",
  tokens: "tokens.txt",
  lexicons: const [],
  rules: "",
);

const _text = DownloadedModel(
  id: "text",
  name: "Text",
  file: "/models/text/model.gguf",
  bytes: 500 * _mb,
  quantisation: "Q4_0",
  contextLength: 4096,
  kvBytesPerToken: 0,
);

void main() {
  // Whisper 400 MB and Kokoro 300 MB hold about 1.4 GB; the text model holds
  // 0.5 GB and its 1 GB KV budget.
  const budget = 2560 * _mb;
  final hears = _hears(400 * _mb);
  final pair = [hears, _speaks(300 * _mb)];

  test("a pair that fits with nothing loaded starts", () {
    expect(() => VoiceMemory(_Phone(budget)).check(pair), returnsNormally);
  });

  test("a pair that does not fit beside a loaded text model is refused", () {
    final memory = VoiceMemory(_Phone(budget, loaded: [_text]));
    expect(
      () => memory.check(pair),
      throwsA(
        isA<LiveFailure>().having(
          (f) => f.message.english,
          "message",
          allOf(contains("Whisper test + Kokoro test"), contains("free")),
        ),
      ),
    );
  });

  test("a model bigger than the whole budget never fits", () {
    final memory = VoiceMemory(_Phone(budget));
    expect(memory.fits(_hears(400 * _mb)), isTrue);
    expect(memory.fits(_hears(1500 * _mb)), isFalse);
  });

  test("a system engine holds nothing of the app's", () {
    expect(nativeRecognition.memory, 0);
    expect(VoiceMemory(_Phone(0)).fits(nativeRecognition), isTrue);
  });

  test(
    "the checked voice refuses before the platform loads anything",
    () async {
      final inner = FakeVoice();
      final voice = MemoryCheckedVoice(
        inner,
        VoiceMemory(_Phone(budget, loaded: [_text])),
      );
      final speaking = SpeakOnDevice(pair.last as SpeechModel);
      await expectLater(
        voice.start(hearing: HearOnDevice(hears), speaking: speaking),
        throwsA(isA<LiveFailure>()),
      );
      expect(inner.listeningWith, isNull);

      // Hearing alone fits beside the text model.
      await voice.start(hearing: HearOnDevice(hears));
      expect(inner.listeningWith, hears);
    },
  );
}
