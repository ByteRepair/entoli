import "dart:async";
import "dart:convert";
import "dart:io";

import "package:entoli_app/data/download.dart" show startDownload;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_voice/file_voice_model_store.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:archive/archive.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "fake_network.dart";
import "../harness.dart";

/// What lands on disk: the marker saying a model is whole, and nothing after a
/// cancel.
void main() {
  late Directory root;
  late FakeNetwork net;
  late FileVoiceModelStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp("voice-models");
    net = FakeNetwork.inHalves({
      "/archive.tar.bz2": _archive(),
      "/model.onnx": List.filled(64, 7),
      "/tokens.txt": List.filled(64, 7),
      "/model.onnx.gz": gzip.encode("weights".codeUnits),
    });
    store = FileVoiceModelStore(
      p.join(root.path, "models"),
      download: startDownload(client: net),
    );
  });

  tearDown(() async {
    net.hold?.complete();
    await root.delete(recursive: true);
  });

  String url(String path) => net.url(path);

  RecognitionModel plainModel({List<VoiceDownload>? downloads}) =>
      RecognitionModel(
        id: "test-stt",
        name: "Test",
        engine: VoiceEngine.senseVoice,
        languages: Verbatim("English"),
        multilingual: false,
        model: "model.onnx",
        tokens: "tokens.txt",
        downloads:
            downloads ??
            [
              VoiceFile(url: url("/model.onnx"), bytes: 64),
              VoiceFile(url: url("/tokens.txt"), bytes: 64),
            ],
      );

  test(
    "a finished download lands where the model says, and is marked whole",
    () async {
      final model = plainModel();
      final seen = await store.install(model).toList();

      expect(await store.installed(), {"test-stt"});
      final dir = await store.directoryOf(model);
      expect(dir, isNotNull);
      expect(File(p.join(dir!, "model.onnx")).existsSync(), isTrue);
      expect(File(p.join(dir, "tokens.txt")).existsSync(), isTrue);
      // Under stt/, not loose in the models directory.
      expect(p.split(dir), containsAllInOrder(["models", "stt", "test-stt"]));
      expect(seen.last.received, 128);
    },
  );

  test("a cancelled download leaves nothing, installed or otherwise", () async {
    net.hold = Completer<void>();
    final model = plainModel();
    final sub = store.install(model).listen(null);
    // Mid-response: the first file exists, which the progress stream does not
    // report at this size (it reports per megabyte).
    await waitFor(
      () => File(p.join(store.directoryFor(model), "model.onnx")).existsSync(),
      what: "the download to be under way",
    );
    // Cancel's future waits for the discard, so there is nothing to poll.
    await sub.cancel();
    expect(Directory(store.directoryFor(model)).existsSync(), isFalse);

    expect(await store.installed(), isEmpty);
  });

  test("a model that will not download is not left half-installed", () async {
    final model = plainModel(
      downloads: [
        VoiceFile(url: url("/model.onnx"), bytes: 64),
        // Nothing answers for this one.
        VoiceFile(url: url("/gone.onnx"), bytes: 64),
      ],
    );

    await expectLater(
      store.install(model),
      emitsThrough(emitsError(isA<Object>())),
    );
    expect(await store.installed(), isEmpty);
    expect(Directory(store.directoryFor(model)).existsSync(), isFalse);
  });

  test(
    "an archive is unpacked with its top-level directory stripped",
    () async {
      final model = SpeechModel(
        id: "test-tts",
        name: "Test voice",
        engine: VoiceEngine.vits,
        languages: Verbatim("English"),
        multilingual: false,
        model: "model.onnx",
        tokens: "tokens.txt",
        lexicons: ["lexicon.txt"],
        rules: "rules.fst",
        downloads: [VoiceArchive(url: url("/archive.tar.bz2"), bytes: 1)],
      );

      await store.install(model).drain<void>();

      final dir = await store.directoryOf(model);
      expect(dir, isNotNull);
      expect(File(p.join(dir!, "model.onnx")).readAsStringSync(), "weights");
      expect(File(p.join(dir, "dict", "words")).existsSync(), isTrue);
      expect(File(p.join(dir, "_archive.tar.bz2")).existsSync(), isFalse);
      expect(p.split(dir), containsAllInOrder(["models", "tts", "test-tts"]));
    },
  );

  test("a gzipped file is saved unzipped, the .gz gone", () async {
    final model = plainModel(
      downloads: [VoiceGzip(url: url("/model.onnx.gz"), bytes: 1)],
    );

    await store.install(model).drain<void>();

    final dir = await store.directoryOf(model);
    expect(dir, isNotNull);
    expect(File(p.join(dir!, "model.onnx")).readAsStringSync(), "weights");
    expect(File(p.join(dir, "model.onnx.gz")).existsSync(), isFalse);
  });

  test(
    "a voice from before the engine's dictionary is not installed",
    () async {
      final model = speechModels.first;
      final dir = Directory(store.directoryFor(model))
        ..createSync(recursive: true);
      File(p.join(dir.path, ".complete")).writeAsStringSync("");
      expect(await store.installed(), isEmpty);
      expect(await store.directoryOf(model), isNull);

      for (final name in [...model.lexicons, model.rules]) {
        File(p.join(dir.path, name)).writeAsStringSync("");
      }
      expect(await store.installed(), {model.id});
      expect(await store.directoryOf(model), dir.path);
    },
  );

  test(
    "installing over a half-finished attempt starts clean; delete takes it all",
    () async {
      final model = plainModel();
      final leftover = Directory(store.directoryFor(model))
        ..createSync(recursive: true);
      File(
        p.join(leftover.path, "junk.onnx"),
      ).writeAsStringSync("half a download");

      await store.install(model).drain<void>();

      expect(File(p.join(leftover.path, "junk.onnx")).existsSync(), isFalse);
      expect(await store.installed(), {"test-stt"});

      await store.delete(model);
      expect(await store.installed(), isEmpty);
      expect(await store.directoryOf(model), isNull);
    },
  );

  group("records", () {
    FileVoiceModelStore reopened() =>
        FileVoiceModelStore(store.root, download: startDownload(client: net));

    Directory unrecorded(String folder, String id) =>
        Directory(p.join(store.root, folder, id))
          ..createSync(recursive: true)
          ..childFile(".complete").writeAsStringSync("");

    test("a download no catalog lists is listed by its record", () async {
      await store.install(plainModel()).drain<void>();

      final again = reopened();
      expect(await again.installed(), {"test-stt"});
      expect(again.modelOf("test-stt")?.name, "Test");
      expect(
        await again.directoryOf(again.modelOf("test-stt")!),
        store.directoryFor(plainModel()),
      );
    });

    test("a download from before records is described and recorded", () async {
      final dir = unrecorded("stt", "whisper-tiny");

      expect(await store.installed(), {"whisper-tiny"});
      expect(store.modelOf("whisper-tiny")?.name, "Whisper tiny");
      expect(dir.childFile("model.json").existsSync(), isTrue);
    });

    test("a record that will not read is skipped, not the list", () async {
      await store.install(plainModel()).drain<void>();
      unrecorded(
        "stt",
        "broken",
      ).childFile("model.json").writeAsStringSync("{not json");
      unrecorded("stt", "nothing-says-what");

      expect(await store.installed(), {"test-stt"});
    });

    test("a model the catalog lists reads as the catalog says", () async {
      final small = voiceModelById("whisper-small")!;
      final dir = unrecorded("stt", small.id);
      for (final name in small.requires) {
        dir.childFile(name).writeAsStringSync("");
      }
      final stale = {...small.toJson(), "name": "Whisper small (old)"};
      dir.childFile("model.json").writeAsStringSync(jsonEncode(stale));

      expect(await store.installed(), {small.id});
      expect(store.modelOf(small.id), same(small));
    });

    test("a download the OS cleared has no directory", () async {
      final model = plainModel();
      await store.install(model).drain<void>();
      await Directory(store.directoryFor(model)).delete(recursive: true);

      expect(await store.directoryOf(model), isNull);
    });
  });
}

extension on Directory {
  File childFile(String name) => File(p.join(path, name));
}

/// A `.tar.bz2` shaped like sherpa-onnx's: one top-level directory named after
/// the model.
List<int> _archive() {
  final archive = Archive()
    ..add(ArchiveFile.string("some-voice-model/model.onnx", "weights"))
    ..add(ArchiveFile.string("some-voice-model/tokens.txt", "a b c"))
    ..add(ArchiveFile.string("some-voice-model/lexicon.txt", "a || a"))
    ..add(ArchiveFile.string("some-voice-model/rules.fst", "rules"))
    ..add(ArchiveFile.string("some-voice-model/dict/words", "data"));
  return BZip2Encoder().encodeBytes(TarEncoder().encodeBytes(archive));
}
