import "dart:io";

import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_voice/on_device_voice.dart";
import "package:entoli_voice/tinyasr_voice.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("languageIn", () {
    const loaded = ["uz-Latn", "uz-Cyrl", "ru"];
    test("takes the asked language's variant", () {
      expect(languageIn(loaded, "uz-Cyrl-UZ"), "uz-Cyrl");
      expect(languageIn(loaded, "ru_RU.UTF-8"), "ru");
      expect(languageIn(loaded, "ru_UA"), "ru");
    });

    test("falls back to the pack's first", () {
      expect(languageIn(loaded, "fr"), "uz-Latn");
    });
  });

  group("tinyAsrPackFor", () {
    final packs = [
      for (final pack in tinyAsrPacks)
        if (const {
          "en-ru-uk",
          "en-es-it-pt",
          "fa",
          "fr-de",
          "uz",
        }.contains(pack.pack))
          pack,
    ];

    test("finds the installed pack that covers a language", () {
      expect(tinyAsrPackFor("uk", packs)?.pack, "en-ru-uk");
      expect(tinyAsrPackFor("de-DE", packs)?.pack, "fr-de");
      expect(tinyAsrPackFor("fa", packs)?.pack, "fa");
      expect(tinyAsrPackFor("uz-Cyrl-UZ", packs)?.pack, "uz");
      expect(tinyAsrPackFor("zz", packs), isNull);
      expect(tinyAsrPackFor(null, packs), isNull);
    });
  });

  group("listener", () {
    late _Process process;
    late OnDeviceVoice voice;
    setUp(() {
      process = _Process();
      voice = OnDeviceVoice(
        const _EmptyStore(),
        "/nowhere",
        process,
        locateTinyAsr: () async => null,
      );
    });

    Future<String> refusal(RecognitionModel model) async {
      try {
        await voice.listener(HearOnDevice(model));
      } on LiveFailure catch (e) {
        return e.message.english;
      }
      fail("listened with ${model.id}");
    }

    test("TinyASR in a build without TinyASR says so", () async {
      expect(
        await refusal(TinyAsrModel([tinyAsrPacks.first])),
        contains("no TinyASR"),
      );
      expect(process.spawned, isEmpty);
    });

    test("a TinyASR build with no pack downloaded says so", () async {
      final here = OnDeviceVoice(
        const _EmptyStore(),
        "/nowhere",
        process,
        locateTinyAsr: () async => "/nowhere/libtinyasr.dylib",
      );
      try {
        await here.listener(HearOnDevice(TinyAsrModel(const [])));
      } on LiveFailure catch (e) {
        expect(e.message.english, contains("not downloaded"));
        expect(process.spawned, isEmpty);
        return;
      }
      fail("listened with no pack installed");
    });

    test("a sherpa model not downloaded says so", () async {
      final whisper = recognitionModels.firstWhere(
        (m) => m.engine == VoiceEngine.whisper,
      );
      expect(await refusal(whisper), contains("not downloaded"));
      expect(process.spawned, isEmpty);
    });
  });

  test("a Silero copy that failed at startup is tried again", () async {
    final root = await Directory.systemTemp.createTemp("vad");
    addTearDown(() => root.delete(recursive: true));
    // A file where the cache directory's parent should be: the copy fails.
    final blocker = File(p.join(root.path, "cache"))..writeAsStringSync("");
    final voice = OnDeviceVoice(
      const _EmptyStore(),
      p.join(blocker.path, "voice"),
      _Process(),
      locateTinyAsr: () async => null,
    );
    final copied = File(p.join(blocker.path, "voice", "silero_vad_v5.onnx"));

    await voice.warmUp();
    expect(copied.existsSync(), isFalse);

    blocker.deleteSync();
    await voice.warmUp();
    expect(copied.existsSync(), isTrue);
  });
}

class _EmptyStore extends VoiceModelStore {
  const _EmptyStore();

  @override
  Future<Set<String>> installed() async => {};

  @override
  List<VoiceModel> downloadedSync() => const [];

  @override
  Future<String?> directoryOf(VoiceModel model) async => null;

  @override
  Stream<DownloadProgress> install(VoiceModel model) => const Stream.empty();

  @override
  Future<void> delete(VoiceModel model) async {}
}

class _Process implements ModelProcess {
  final spawned = <String>[];

  @override
  Future<Worker> spawn(WorkerKind kind, List<Object?> argument) {
    spawned.add(kind.name);
    throw StateError("nothing should be spawned");
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
