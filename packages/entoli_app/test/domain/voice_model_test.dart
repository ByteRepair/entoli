import "dart:convert";

import "package:entoli_core/model/voice_model.dart";
import "package:flutter_test/flutter_test.dart";

/// The catalog is data, so what is worth pinning is that it holds together:
/// an entry naming a file nothing fetches is voice mode failing to start after
/// a hundred-megabyte download.

/// The models downloaded rather than the system's, which have no files.
final sherpaModels = <VoiceModel>[
  ...recognitionModels,
  ...legacyVoiceModels,
  ...speechModels,
  ...tinyAsrPacks,
];

/// The catalog's pack for [name] (`en-ru-uk` names `tinyasr-en-ru-uk`).
TinyAsrPack packFor(String name) => tinyAsrPackById("tinyasr-$name")!;

void main() {
  test("every id is unique — it is the directory a model installs into", () {
    final ids = voiceCatalog.map((m) => m.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    final packs = tinyAsrPacks.map((m) => m.id).toList();
    expect(packs.toSet(), hasLength(packs.length));
    expect(ids.toSet().intersection(packs.toSet()), isEmpty);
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

  test("an MLX model is pinned and runs on MLX alone", () {
    final mlx = [
      ...recognitionModels,
      ...speechModels,
    ].where((m) => mlxEngines.contains(m.engine));
    expect(mlx.map((m) => m.id), [
      "mlx-whisper-large-v3-turbo",
      "mlx-phonon-31m-en",
    ]);
    for (final model in mlx) {
      expect(model, anyOf(isA<MlxRecognitionModel>(), isA<MlxSpeechModel>()));
      expect(sherpaEngines, isNot(contains(model.engine)), reason: model.id);
      expect(model.requires, isEmpty, reason: model.id);
      for (final download in model.downloads) {
        // A commit, not a branch: the loader reads these files by name.
        expect(
          download.url,
          matches(RegExp(r"/resolve/[0-9a-f]{40}/")),
          reason: download.url,
        );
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
    for (final model in [...voiceCatalog, ...tinyAsrPacks]) {
      final many = switch (model) {
        // A dialect or script variant of one language is not another one.
        TinyAsrPack(:final codes) =>
          {for (final code in codes) TinyAsrPack.base(code)}.length > 1,
        TinyAsrModel(:final packs) => packs.any((p) => p.multilingual),
        _ => const {
          "whisper-tiny",
          "whisper-base",
          "sense-voice",
          "whisper-small",
          "kokoro-multi-lang",
          "mlx-whisper-large-v3-turbo",
        }.contains(model.id),
      };
      expect(model.multilingual, many, reason: model.id);
    }
    expect(packFor("ar").multilingual, isFalse);
    expect(packFor("zh").multilingual, isFalse);
    expect(packFor("uz").multilingual, isTrue);
  });

  test("TinyASR comes first, and each pack is its files", () {
    expect(recognitionModels.first, isA<TinyAsrModel>());
    expect(recognitionModels.first.id, "tinyasr");
    expect(tinyAsrPacks.first.id, "tinyasr-en-ru-uk");
    // The model's own file is tinylid, once, in its own directory.
    final model = recognitionModels.first as TinyAsrModel;
    expect(model.downloads.cast<VoiceGzip>().map((d) => d.path), [
      TinyAsrModel.lidFile,
    ]);
    for (final pack in tinyAsrPacks) {
      expect(pack.downloads.cast<VoiceGzip>().map((d) => d.path), [
        pack.file,
      ], reason: pack.id);
      expect(pack.requires, [pack.file], reason: pack.id);
      expect(pack.codes, isNotEmpty, reason: pack.id);
    }
  });

  test("a pack hears what its .tzf declares, not what its name splits", () {
    // The pinned files' TZF headers: script variants and dialects the pack
    // name does not name.
    expect(packFor("uz").codes, [
      "en",
      "uz-Latn",
      "uz-Latin-Russian",
      "uz-Cyrl",
    ]);
    expect(packFor("zh").codes, ["zh-Hans", "zh-Hant"]);
    expect(packFor("ku").codes, ["ku-Kurmanji", "ku-Sorani"]);
    expect(packFor("ja").codes, ["ja", "ja-Hira", "ja-Kana"]);
    expect(packFor("bg-sr-hr-bs-sl-mk").codes, [
      "bg",
      "sr",
      "sr_latn",
      "hr",
      "bs",
      "sl",
      "mk",
    ]);
    expect(packFor("ar").codes, hasLength(12));
    expect(packFor("en-ru-uk").codes, ["en", "ru", "uk"]);
    // A pack's row names each language once; a variant is named as itself.
    expect(packFor("uz").languages.english, "English, Oʻzbekcha");
    expect(packFor("ar").languages.english, "العربية");
    expect(TinyAsrPack.endonym("uz-Cyrl"), "Ўзбекча (кирилл)");
    expect(TinyAsrPack.endonym("zh-Hant"), "繁體中文");
    expect(TinyAsrPack.endonym("sr_latn"), "Srpski (latinica)");
    expect(TinyAsrPack.endonym("sr"), "Српски");
    expect(TinyAsrPack.endonym("no-Nynorsk"), "Norsk nynorsk");
    // One language's variants are one language; `uz` also hears English.
    expect(tinyAsrManyLanguages(packFor("ar").codes), isFalse);
    expect(tinyAsrManyLanguages(packFor("zh").codes), isFalse);
    expect(tinyAsrManyLanguages(packFor("uz").codes), isTrue);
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

  test("a TinyASR record that names no pack is refused", () {
    expect(
      () => VoiceModel.fromJson({
        "id": "not-tinyasr",
        "name": "TinyASR",
        "engine": "tinyasr",
        "multilingual": false,
        "downloads": <Object?>[],
      }),
      throwsFormatException,
    );
    // The model's own record is the shared tinylid's.
    final lid = VoiceModel.fromJson(
      jsonDecode(jsonEncode(tinyAsrLid.toJson())) as Map<String, Object?>,
    );
    expect(lid, isA<TinyAsrModel>());
    expect(lid.id, tinyAsrModelId);
  });

  test("a legacy model is in no catalog, so only its record lists it", () {
    for (final model in legacyVoiceModels) {
      expect(voiceModelById(model.id), isNull);
    }
  });

  group("TinyAsrPack.languageFor", () {
    const codes = ["nl", "sv", "no", "da", "is", "af"];
    test("takes a tag, a locale or a written standard", () {
      expect(TinyAsrPack.languageFor("sv-SE", codes), "sv");
      expect(TinyAsrPack.languageFor("da_DK.UTF-8", codes), "da");
      expect(TinyAsrPack.languageFor("nb-NO", codes), "no");
      expect(TinyAsrPack.languageFor("fr", codes), isNull);
      expect(TinyAsrPack.languageFor(null, codes), isNull);
    });

    test("prefers the script the tag names", () {
      const uz = ["uz", "uz-Cyrl"];
      expect(TinyAsrPack.languageFor("uz-Cyrl-UZ", uz), "uz-Cyrl");
      expect(TinyAsrPack.languageFor("uz-Latn", uz), "uz");
    });

    test("matches a declared script variant, underscore and all", () {
      const declared = ["bg", "sr", "sr_latn", "hr"];
      expect(TinyAsrPack.languageFor("sr_latn", declared), "sr_latn");
      expect(TinyAsrPack.languageFor("sr-Latn-RS", declared), "sr_latn");
      expect(TinyAsrPack.languageFor("sr", declared), "sr");
      const norwegian = ["nl", "no-Bokmål", "no-Nynorsk"];
      expect(TinyAsrPack.languageFor("no-Nynorsk", norwegian), "no-Nynorsk");
      expect(TinyAsrPack.languageFor("nn-NO", norwegian), "no-Bokmål");
    });
  });

  group("tinyAsrPackFor", () {
    final packs = [
      for (final pack in tinyAsrPacks)
        if (pack.pack == "en-ru-uk" ||
            pack.pack == "en-es-it-pt" ||
            pack.pack == "en-fa" ||
            pack.pack == "fa" ||
            pack.pack == "fr-de" ||
            pack.pack == "uz" ||
            pack.pack == "nl-sv-no-da-is-af" ||
            pack.pack == "bg-sr-hr-bs-sl-mk")
          pack,
    ];
    TinyAsrPack? find(String? tag) => tinyAsrPackFor(tag, packs);

    test("a one-language pack wins over one that merely covers it", () {
      expect(find("fa")?.pack, "fa");
      expect(find("fa-IR")?.pack, "fa");
    });

    test("prefers a pack whose first language is the asked one", () {
      expect(find("fr")?.pack, "fr-de");
      expect(find("de")?.pack, "fr-de");
      expect(find("en")?.pack, "en-ru-uk");
      expect(find("uk")?.pack, "en-ru-uk");
      expect(find("uz-Cyrl-UZ")?.pack, "uz");
    });

    test("a declared variant finds the pack that declares it", () {
      expect(find("no-Nynorsk")?.pack, "nl-sv-no-da-is-af");
      expect(find("sr_latn")?.pack, "bg-sr-hr-bs-sl-mk");
      expect(find("uz-Latin-Russian")?.pack, "uz");
    });

    test("nothing where no pack covers it", () {
      expect(find("zz"), isNull);
      expect(find(null), isNull);
    });
  });

  test("looking one up by id finds it, and an unknown one finds nothing", () {
    expect(voiceModelById("whisper-small")?.name, "Whisper small");
    expect(voiceModelById("tinyasr-en-ru-uk"), isNull);
    expect(tinyAsrPackById("tinyasr-nope"), isNull);
    expect(tinyAsrPackById("tinyasr-en-ru-uk")?.pack, "en-ru-uk");
    expect(catalogOrLegacyVoiceModel("tinyasr-en-ru-uk"), isA<TinyAsrPack>());
    expect(catalogOrLegacyVoiceModel("whisper-tiny"), isNotNull);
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
    // The installed packs' declared languages, once each, in catalog order;
    // with none picked, tinylid hears which one is spoken when it is installed.
    final tiny = TinyAsrModel([
      tinyAsrPacks.first,
    ], hasLid: true).voiceLanguages;
    expect(tiny, isA<ListedVoiceLanguages>());
    expect((tiny as ListedVoiceLanguages).languages.map((l) => l.tag), [
      "en",
      "ru",
      "uk",
    ]);
    expect(tiny.languages.first.name, "English");
    expect(tiny.detects, isTrue);

    final two = TinyAsrModel([
      TinyAsrPack("el", bytes: 1),
      tinyAsrPacks.first,
    ], hasLid: true).voiceLanguages;
    expect((two as ListedVoiceLanguages).languages.map((l) => l.tag), [
      "el",
      "en",
      "ru",
      "uk",
    ]);
    expect(two.detects, isTrue);

    // A pack's script variants and dialects are pickable by their own codes.
    final uz = TinyAsrModel([packFor("uz")], hasLid: true).voiceLanguages;
    expect((uz as ListedVoiceLanguages).languages.map((l) => l.tag), [
      "en",
      "uz-Latn",
      "uz-Latin-Russian",
      "uz-Cyrl",
    ]);
    expect(uz.languages.last.name, "Ўзбекча (кирилл)");

    // One language's variants are not something tinylid can choose between.
    final ar = TinyAsrModel([packFor("ar")], hasLid: true).voiceLanguages;
    expect(ar, isA<ListedVoiceLanguages>());
    expect((ar as ListedVoiceLanguages).languages, hasLength(12));
    expect(ar.detects, isFalse);

    // One language, or none installed, has nothing to choose.
    expect(
      TinyAsrModel([TinyAsrPack("el", bytes: 1)]).voiceLanguages,
      isA<NoVoiceLanguages>(),
    );
    expect(tinyAsrLid.voiceLanguages, isA<NoVoiceLanguages>());

    // Without the shared tinylid there is no Detect, only the device's.
    final old = TinyAsrModel([
      TinyAsrPack("el", bytes: 1),
      TinyAsrPack("fa", bytes: 1),
    ]).voiceLanguages;
    expect((old as ListedVoiceLanguages).detects, isFalse);
  });

  test("TinyASR holds tinylid and its largest pack, one pack at a time", () {
    final small = TinyAsrPack("el", bytes: 10);
    final large = TinyAsrPack("fa", bytes: 30);
    expect(
      TinyAsrModel([small, large]).memory,
      tinyAsrLid.memory + large.memory,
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
    // Whisper hears any language unasked, the rest are one already, and a
    // TinyASR pack is a download, not a model with a picker of its own.
    for (final model in sherpaModels) {
      expect(model.voiceLanguages, isA<NoVoiceLanguages>(), reason: model.id);
    }
  });
}

Iterable<String> _needs(VoiceModel model) => switch (model) {
  TinyAsrModel() => [TinyAsrModel.lidFile],
  TinyAsrPack() => [model.file],
  // What mlx-audio-swift opens by name; a tokenizer it cannot find locally it
  // fetches, which an offline voice model must not.
  MlxRecognitionModel() => [
    "config.json",
    "model.safetensors",
    "tokenizer.json",
    "tokenizer_config.json",
  ],
  MlxSpeechModel() => [
    "config.json",
    "model.safetensors",
    "default-voice.safetensors",
    "tokenizer.model",
  ],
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
