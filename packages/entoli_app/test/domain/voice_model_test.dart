import "dart:convert";

import "package:entoli_core/model/voice_model.dart";
import "package:flutter_test/flutter_test.dart";

/// The catalog is data, so what is worth pinning is that it holds together:
/// an entry naming a file nothing fetches is voice mode failing to start after
/// a hundred-megabyte download.

/// The models downloaded rather than the system's, which have no files.
final sherpaModels = <VoiceModel>[
  ...recognitionModels,
  ...retiredRecognitionModels,
  ...speechModels,
];

void main() {
  test("every id is unique — it is the directory a model installs into", () {
    final ids = voiceCatalog.map((m) => m.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
  });

  test("every model has something to fetch, and says what it weighs", () {
    for (final model in sherpaModels) {
      expect(model.downloads, isNotEmpty, reason: model.id);
      expect(model.bytes, greaterThan(0), reason: model.id);
      for (final download in model.downloads) {
        expect(
          download.bytes,
          greaterThan(0),
          reason: "${model.id} ${download.url}",
        );
        expect(
          Uri.tryParse(download.url)?.isScheme("https"),
          isTrue,
          reason: model.id,
        );
      }
    }
  });

  test("a file the engine needs is a file something downloads", () {
    for (final model in sherpaModels) {
      // An archive brings a directory with it, so its contents are its own
      // business; individual files have to be named by a download.
      if (model.downloads.any((d) => d is VoiceArchive)) continue;
      final fetched = {
        for (final download in model.downloads)
          if (download case VoiceFile(:final path) || VoiceGzip(:final path))
            path,
      };
      for (final needed in _needs(model)) {
        expect(fetched, contains(needed), reason: model.id);
      }
    }
  });

  test("each engine gets the files it takes", () {
    for (final model in sherpaModels) {
      switch (model) {
        case RecognitionModel(engine: VoiceEngine.whisper):
          expect(model.encoder, isNotNull, reason: model.id);
          expect(model.decoder, isNotNull, reason: model.id);
        case RecognitionModel(engine: VoiceEngine.moonshine):
          expect(model.preprocessor, isNotNull, reason: model.id);
          expect(model.uncachedDecoder, isNotNull, reason: model.id);
          expect(model.cachedDecoder, isNotNull, reason: model.id);
        case RecognitionModel(engine: VoiceEngine.senseVoice):
          expect(model.model, isNotNull, reason: model.id);
        case SpeechModel(engine: VoiceEngine.kokoro || VoiceEngine.kitten):
          expect(model.voices, isNotNull, reason: model.id);
        default:
          break;
      }
    }
  });

  test("recognition models install under stt and speech models under tts", () {
    for (final model in recognitionModels) {
      expect(model.folder, "stt");
    }
    for (final model in speechModels) {
      expect(model.folder, "tts");
    }
  });

  test("a multilingual model is the only kind that wears the badge", () {
    for (final model in voiceCatalog) {
      final many = switch (model) {
        TinyAsrModel(:final codes) => codes.length > 1,
        _ => const {
          "whisper-tiny",
          "whisper-base",
          "sense-voice",
          "whisper-small",
          "kokoro-multi-lang",
        }.contains(model.id),
      };
      expect(model.multilingual, many, reason: model.id);
    }
  });

  test("TinyASR comes first; a pack is its file, with tinylid if many", () {
    expect(recognitionModels.first, defaultTinyAsr);
    for (final model in recognitionModels.whereType<TinyAsrModel>()) {
      expect(model.downloads.cast<VoiceGzip>().map((d) => d.path), [
        model.file,
        ?model.lid,
      ], reason: model.id);
      expect(model.lid != null, model.multilingual, reason: model.id);
      expect(model.codes, isNotEmpty, reason: model.id);
    }
  });

  test("a model read back from its record is the one that was recorded", () {
    for (final model in sherpaModels) {
      final back = VoiceModel.fromJson(
        jsonDecode(jsonEncode(model.toJson())) as Map<String, Object?>,
      );
      expect(back.runtimeType, model.runtimeType, reason: model.id);
      expect(back.toJson(), model.toJson(), reason: model.id);
      expect(_needs(back), _needs(model), reason: model.id);
    }
  });

  test("a system sentinel has nothing to record", () {
    expect(
      () => VoiceModel.fromJson(nativeRecognition.toJson()),
      throwsFormatException,
    );
  });

  test("the retired models are installable no more but still looked up", () {
    for (final model in retiredRecognitionModels) {
      expect(recognitionModels, isNot(contains(model)));
      expect(voiceModelById(model.id), model);
    }
  });

  group("TinyAsrModel.languageFor", () {
    const codes = ["nl", "sv", "no", "da", "is", "af"];
    test("takes a tag, a locale or a written standard", () {
      expect(TinyAsrModel.languageFor("sv-SE", codes), "sv");
      expect(TinyAsrModel.languageFor("da_DK.UTF-8", codes), "da");
      expect(TinyAsrModel.languageFor("nb-NO", codes), "no");
      expect(TinyAsrModel.languageFor("fr", codes), isNull);
      expect(TinyAsrModel.languageFor(null, codes), isNull);
    });

    test("prefers the script the tag names", () {
      const uz = ["uz", "uz-Cyrl"];
      expect(TinyAsrModel.languageFor("uz-Cyrl-UZ", uz), "uz-Cyrl");
      expect(TinyAsrModel.languageFor("uz-Latn", uz), "uz");
    });
  });

  test("looking one up by id finds it, and an unknown one finds nothing", () {
    expect(voiceModelById("whisper-tiny")?.name, "Whisper tiny");
    expect(voiceModelById("nothing-like-this"), isNull);
    expect(voiceModelById(null), isNull);
  });

  test("a model either names every speaker or names none", () {
    for (final model in speechModels) {
      final names = model.speakerNames;
      expect(
        names,
        anyOf(isEmpty, hasLength(model.speakers)),
        reason: model.id,
      );
      expect(names.toSet(), hasLength(names.length), reason: model.id);
      expect(names, isNot(contains("")), reason: model.id);
    }
    // A model with more than one voice is expected to name them; only a
    // single-voice model is left to number them.
    final silent = [
      for (final m in speechModels)
        if (m.speakers > 1 && m.speakerNames.isEmpty) m.id,
    ];
    expect(silent, isEmpty);
  });

  test("speaker names are the ones upstream lists, in speaker-id order", () {
    SpeechModel speech(String id) => voiceModelById(id) as SpeechModel;
    // KittenTTS v0.8's voice_aliases against the sherpa-onnx sid table.
    expect(speech("kitten-nano-en").speakerNames, [
      "Jasper",
      "Bella",
      "Bruno",
      "Luna",
      "Hugo",
      "Rosie",
      "Leo",
      "Kiki",
    ]);
    // kokoro-multi-lang-v1_1's sid -> name table.
    final kokoro = speech("kokoro-multi-lang");
    expect(kokoro.speakerNames.take(4), ["Maple", "Sol", "Vale", "zf_001"]);
    expect(kokoro.speakerNames[58], "zm_009");
    expect(kokoro.speakerNames.last, "zm_100");
  });

  test("a model says which languages can be picked for it", () {
    // A multi-language TinyASR pack lists its own, and hears which one is
    // spoken when none is picked.
    final tiny = defaultTinyAsr.voiceLanguages;
    expect(tiny, isA<ListedVoiceLanguages>());
    expect((tiny as ListedVoiceLanguages).languages.map((l) => l.tag), [
      "en",
      "ru",
      "uk",
    ]);
    expect(tiny.languages.first.name, "English");
    expect(tiny.detects, isTrue);

    // A pack of one has nothing to choose.
    expect(
      TinyAsrModel("el", bytes: 1).voiceLanguages,
      isA<NoVoiceLanguages>(),
    );
  });

  test("the system's own engines answer with the platform's languages", () {
    for (final model in [
      nativeRecognition,
      nativeSpeech,
      iosRecognition,
      iosSpeech,
      macosRecognition,
      macosSpeech,
    ]) {
      expect(
        model.voiceLanguages,
        isA<SystemVoiceLanguages>(),
        reason: model.id,
      );
    }
  });

  test("the other downloaded models offer no language to pick", () {
    // Whisper hears any language unasked and the rest are one already.
    for (final model in sherpaModels) {
      if (model is TinyAsrModel && model.multilingual) continue;
      expect(model.voiceLanguages, isA<NoVoiceLanguages>(), reason: model.id);
    }
  });
}

Iterable<String> _needs(VoiceModel model) => switch (model) {
  TinyAsrModel() => [model.file, ?model.lid],
  RecognitionModel() => [
    model.tokens,
    ?model.model,
    ?model.encoder,
    ?model.decoder,
    ?model.preprocessor,
    ?model.uncachedDecoder,
    ?model.cachedDecoder,
  ],
  SpeechModel() => [model.model, model.tokens, ?model.voices],
};
