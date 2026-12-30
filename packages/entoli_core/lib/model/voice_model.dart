/// The voice models Entoli offers, as data: what each one is, what it costs to
/// fetch, and what its files are called once it is installed. `voice.dart` is
/// what runs them and `voice_model_store.dart` is what puts them on disk.
///
/// Sizes are the download's, exact, so the settings page can say what a row
/// will cost before anything is fetched.
library;

import "l10n/translation.dart";

sealed class VoiceDownload {
  const VoiceDownload({required this.url, required this.bytes});

  final String url;

  /// What the server will send: the downloader believes `Content-Length` when
  /// it gets one, and this is what the row says beforehand.
  final int bytes;
}

/// Saved under the model's own directory. Recognition models are two to four of
/// these, straight off HuggingFace — which skips the fp32 copies the release
/// tarballs carry beside the int8 ones.
class VoiceFile extends VoiceDownload {
  const VoiceFile({required super.url, required super.bytes});

  /// Derived rather than given: a name that disagreed with its URL would be a
  /// model installed under something the engine cannot find.
  String get path => url.split("/").last;
}

/// A `.tar.bz2` unpacked into the model's directory. Every entry's first path
/// segment is dropped: these archives hold one top-level directory named after
/// the model.
class VoiceArchive extends VoiceDownload {
  const VoiceArchive({required super.url, required super.bytes});
}

/// Which sherpa-onnx family a model belongs to. `androidRecognition`/
/// `androidSpeech` are the system engines, routed to a platform channel rather
/// than the onnx adapter.
enum VoiceEngine {
  whisper,
  moonshine,
  senseVoice,
  vits,
  kokoro,
  kitten,
  androidRecognition,
  androidSpeech,
  iosRecognition,
  iosSpeech,
  macosRecognition,
  macosSpeech,
}

sealed class VoiceModel {
  const VoiceModel({
    required this.id,
    required this.name,
    required this.engine,
    required this.languages,
    required this.multilingual,
    required this.downloads,
    this.note,
    this.parameters,
    this.licence,
  });

  /// Stable, and the name of the directory it installs into: renaming one
  /// orphans what a user already downloaded.
  final String id;

  final String name;
  final VoiceEngine engine;

  final Phrase languages;

  /// Whether the row wears the multilingual badge. Read off the model rather
  /// than off [languages], which is prose.
  final bool multilingual;

  /// Anything else worth knowing before downloading it. Null where the name and
  /// the languages say enough.
  final Phrase? note;

  /// As the model card writes them, for the row's tags.
  final String? parameters;
  final String? licence;

  final List<VoiceDownload> downloads;

  int get bytes => downloads.fold(0, (sum, d) => sum + d.bytes);

  /// Whether this is one of the system sentinels: a pick that means "use the OS
  /// engine" rather than a downloaded model.
  bool get isNative => _systemEngines.contains(engine);

  /// Which of [voiceFolders] it installs into.
  String get folder;

  /// Files an install from before the engine wanted them may lack, which
  /// makes it one to fetch again.
  Iterable<String> get requires => const [];
}

/// The two halves of the model directory: a store walks these, so a model's
/// [VoiceModel.folder] must name one of them.
const voiceFolders = ["stt", "tts"];

/// What listens. [tokens] is every engine's; the rest are the union of what the
/// three recognition families take.
class RecognitionModel extends VoiceModel {
  const RecognitionModel({
    required super.id,
    required super.name,
    required super.engine,
    required super.languages,
    required super.multilingual,
    required super.downloads,
    required this.tokens,
    super.note,
    super.parameters,
    super.licence,
    this.model,
    this.encoder,
    this.decoder,
    this.preprocessor,
    this.uncachedDecoder,
    this.cachedDecoder,
  });

  @override
  String get folder => "stt";

  final String tokens;

  /// SenseVoice: the whole model in one file.
  final String? model;

  /// Whisper and Moonshine.
  final String? encoder;

  /// Whisper.
  final String? decoder;

  /// Moonshine, which splits its decoder in two and preprocesses separately.
  final String? preprocessor;
  final String? uncachedDecoder;
  final String? cachedDecoder;
}

class SpeechModel extends VoiceModel {
  const SpeechModel({
    required super.id,
    required super.name,
    required super.engine,
    required super.languages,
    required super.multilingual,
    required super.downloads,
    required this.model,
    required this.tokens,
    super.note,
    super.parameters,
    super.licence,
    this.voices,
    required this.lexicons,
    required this.rules,
    this.speakers = 1,
    this.speakerNames = const [],
  });

  @override
  String get folder => "tts";

  @override
  Iterable<String> get requires => [...lexicons, rules];

  final String model;
  final String tokens;

  /// Kokoro and Kitten keep their speakers in one file beside the model.
  final String? voices;

  /// How each word is pronounced, one file per language: the engine knows no
  /// other way, so a word in none of them is skipped.
  final List<String> lexicons;

  /// What spells out numbers, times and money before [lexicons] is asked: a
  /// digit is in none of them.
  final String rules;

  /// How many voices it has; more than one puts a voice picker beside the model
  /// in settings.
  final int speakers;

  /// One name per speaker, in [speakers] order; empty where the model names
  /// none and the picker falls back to numbers.
  final List<String> speakerNames;
}

const _hf = "https://huggingface.co";
const _release =
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models";

const _whisperTiny = "$_hf/csukuangfj/sherpa-onnx-whisper-tiny/resolve/main";
const _whisperBase = "$_hf/csukuangfj/sherpa-onnx-whisper-base/resolve/main";
const _whisperSmall = "$_hf/csukuangfj/sherpa-onnx-whisper-small/resolve/main";
const _moonshineTiny =
    "$_hf/csukuangfj/sherpa-onnx-moonshine-tiny-en-int8/resolve/main";
const _senseVoice =
    "$_hf/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main";

/// What listens, roughly smallest first. Whisper tiny is the default because
/// it is the smallest model that understands 99 languages.
final recognitionModels = <RecognitionModel>[
  RecognitionModel(
    id: "whisper-tiny",
    name: "Whisper tiny",
    engine: VoiceEngine.whisper,
    languages: Phrase((tr) => tr.catalog.languages99),
    multilingual: true,
    note: Phrase((tr) => tr.catalog.theSmallestAndFastestMultilingual),
    parameters: "39M",
    licence: "MIT",
    encoder: "tiny-encoder.int8.onnx",
    decoder: "tiny-decoder.int8.onnx",
    tokens: "tiny-tokens.txt",
    downloads: [
      VoiceFile(url: "$_whisperTiny/tiny-encoder.int8.onnx", bytes: 12937772),
      VoiceFile(url: "$_whisperTiny/tiny-decoder.int8.onnx", bytes: 89855401),
      VoiceFile(url: "$_whisperTiny/tiny-tokens.txt", bytes: 816730),
    ],
  ),
  RecognitionModel(
    id: "moonshine-tiny-en",
    name: "Moonshine tiny",
    engine: VoiceEngine.moonshine,
    languages: Phrase((tr) => tr.catalog.englishLanguage),
    multilingual: false,
    note: Phrase((tr) => tr.catalog.lowestLatencyTranscribesOnlyThe),
    parameters: "27M",
    licence: "MIT",
    preprocessor: "preprocess.onnx",
    encoder: "encode.int8.onnx",
    uncachedDecoder: "uncached_decode.int8.onnx",
    cachedDecoder: "cached_decode.int8.onnx",
    tokens: "tokens.txt",
    downloads: [
      VoiceFile(url: "$_moonshineTiny/preprocess.onnx", bytes: 6800738),
      VoiceFile(url: "$_moonshineTiny/encode.int8.onnx", bytes: 18249187),
      VoiceFile(
        url: "$_moonshineTiny/uncached_decode.int8.onnx",
        bytes: 53216096,
      ),
      VoiceFile(
        url: "$_moonshineTiny/cached_decode.int8.onnx",
        bytes: 45264830,
      ),
      VoiceFile(url: "$_moonshineTiny/tokens.txt", bytes: 436688),
    ],
  ),
  RecognitionModel(
    id: "whisper-base",
    name: "Whisper base",
    engine: VoiceEngine.whisper,
    languages: Phrase((tr) => tr.catalog.languages99),
    multilingual: true,
    note: Phrase((tr) => tr.catalog.moreAccurateThanWhisperTiny),
    parameters: "74M",
    licence: "MIT",
    encoder: "base-encoder.int8.onnx",
    decoder: "base-decoder.int8.onnx",
    tokens: "base-tokens.txt",
    downloads: [
      VoiceFile(url: "$_whisperBase/base-encoder.int8.onnx", bytes: 29120534),
      VoiceFile(url: "$_whisperBase/base-decoder.int8.onnx", bytes: 130672026),
      VoiceFile(url: "$_whisperBase/base-tokens.txt", bytes: 816730),
    ],
  ),
  RecognitionModel(
    id: "sense-voice",
    name: "SenseVoice small",
    engine: VoiceEngine.senseVoice,
    languages: Phrase((tr) => tr.catalog.chineseEnglishJapaneseKoreanCantonese),
    multilingual: true,
    note: Phrase((tr) => tr.catalog.severalTimesFasterThanWhisper),
    model: "model.int8.onnx",
    tokens: "tokens.txt",
    downloads: [
      VoiceFile(url: "$_senseVoice/model.int8.onnx", bytes: 239233841),
      VoiceFile(url: "$_senseVoice/tokens.txt", bytes: 315894),
    ],
  ),
  RecognitionModel(
    id: "whisper-small",
    name: "Whisper small",
    engine: VoiceEngine.whisper,
    languages: Phrase((tr) => tr.catalog.languages99),
    multilingual: true,
    note: Phrase((tr) => tr.catalog.theMostAccurateBestSuited),
    parameters: "244M",
    licence: "MIT",
    encoder: "small-encoder.int8.onnx",
    decoder: "small-decoder.int8.onnx",
    tokens: "small-tokens.txt",
    downloads: [
      VoiceFile(
        url: "$_whisperSmall/small-encoder.int8.onnx",
        bytes: 112442483,
      ),
      VoiceFile(
        url: "$_whisperSmall/small-decoder.int8.onnx",
        bytes: 262226114,
      ),
      VoiceFile(url: "$_whisperSmall/small-tokens.txt", bytes: 816730),
    ],
  ),
];

const _englishLexicon = "lexicon-en-us.txt";
const _englishLexiconFile = VoiceFile(
  url: "$_release/$_englishLexicon",
  bytes: 6305773,
);

const _englishRules = "english_tn.fst";
const _englishRulesArchive = VoiceArchive(
  url: "$_release/english-tn.tar.bz2",
  bytes: 359717,
);

/// What speaks. Kokoro is the only multilingual one here: Piper covers over
/// fifty languages one model at a time.
final speechModels = <SpeechModel>[
  SpeechModel(
    id: "piper-en_US-amy",
    name: "Piper (Amy)",
    engine: VoiceEngine.vits,
    languages: Phrase((tr) => tr.catalog.englishLanguage),
    multilingual: false,
    note: Phrase((tr) => tr.catalog.aSingleLightweightVoice),
    model: "en_US-amy-low.onnx",
    tokens: "tokens.txt",
    lexicons: [_englishLexicon],
    rules: _englishRules,
    downloads: [
      VoiceArchive(
        url: "$_release/vits-piper-en_US-amy-low-int8.tar.bz2",
        bytes: 21099246,
      ),
      _englishLexiconFile,
      _englishRulesArchive,
    ],
  ),
  SpeechModel(
    id: "kitten-nano-en",
    name: "Kitten nano",
    engine: VoiceEngine.kitten,
    languages: Phrase((tr) => tr.catalog.englishLanguage),
    multilingual: false,
    note: Phrase((tr) => tr.catalog.eightVoicesInASmall),
    parameters: "15M",
    licence: "Apache-2.0",
    model: "model.int8.onnx",
    voices: "voices.bin",
    tokens: "tokens.txt",
    lexicons: [_englishLexicon],
    rules: _englishRules,
    speakers: 8,
    // sid order as the v0.8 model card's voice_aliases names them.
    speakerNames: const [
      "Jasper",
      "Bella",
      "Bruno",
      "Luna",
      "Hugo",
      "Rosie",
      "Leo",
      "Kiki",
    ],
    downloads: [
      VoiceArchive(
        url: "$_release/kitten-nano-en-v0_8-int8.tar.bz2",
        bytes: 31220690,
      ),
      _englishLexiconFile,
      _englishRulesArchive,
    ],
  ),
  SpeechModel(
    id: "kokoro-multi-lang",
    name: "Kokoro",
    engine: VoiceEngine.kokoro,
    languages: Phrase((tr) => tr.catalog.englishChinese),
    multilingual: true,
    note: Phrase((tr) => tr.catalog.theHighestQualityAndThe),
    parameters: "82M",
    licence: "Apache-2.0",
    model: "model.int8.onnx",
    voices: "voices.bin",
    tokens: "tokens.txt",
    lexicons: ["lexicon-us-en.txt", "lexicon-gb-en.txt", "lexicon-zh.txt"],
    rules: _englishRules,
    speakers: 103,
    // The v1_1 speaker map: named voices go by their name, and a voice whose
    // name is only digits (`zf_001`) keeps the id that says which it is.
    speakerNames: const [
      "Maple",
      "Sol",
      "Vale",
      "zf_001",
      "zf_002",
      "zf_003",
      "zf_004",
      "zf_005",
      "zf_006",
      "zf_007",
      "zf_008",
      "zf_017",
      "zf_018",
      "zf_019",
      "zf_021",
      "zf_022",
      "zf_023",
      "zf_024",
      "zf_026",
      "zf_027",
      "zf_028",
      "zf_032",
      "zf_036",
      "zf_038",
      "zf_039",
      "zf_040",
      "zf_042",
      "zf_043",
      "zf_044",
      "zf_046",
      "zf_047",
      "zf_048",
      "zf_049",
      "zf_051",
      "zf_059",
      "zf_060",
      "zf_067",
      "zf_070",
      "zf_071",
      "zf_072",
      "zf_073",
      "zf_074",
      "zf_075",
      "zf_076",
      "zf_077",
      "zf_078",
      "zf_079",
      "zf_083",
      "zf_084",
      "zf_085",
      "zf_086",
      "zf_087",
      "zf_088",
      "zf_090",
      "zf_092",
      "zf_093",
      "zf_094",
      "zf_099",
      "zm_009",
      "zm_010",
      "zm_011",
      "zm_012",
      "zm_013",
      "zm_014",
      "zm_015",
      "zm_016",
      "zm_020",
      "zm_025",
      "zm_029",
      "zm_030",
      "zm_031",
      "zm_033",
      "zm_034",
      "zm_035",
      "zm_037",
      "zm_041",
      "zm_045",
      "zm_050",
      "zm_052",
      "zm_053",
      "zm_054",
      "zm_055",
      "zm_056",
      "zm_057",
      "zm_058",
      "zm_061",
      "zm_062",
      "zm_063",
      "zm_064",
      "zm_065",
      "zm_066",
      "zm_068",
      "zm_069",
      "zm_080",
      "zm_081",
      "zm_082",
      "zm_089",
      "zm_091",
      "zm_095",
      "zm_096",
      "zm_097",
      "zm_098",
      "zm_100",
    ],
    downloads: [
      VoiceArchive(
        url: "$_release/kokoro-int8-multi-lang-v1_1.tar.bz2",
        bytes: 147031220,
      ),
      _englishRulesArchive,
    ],
  ),
];

/// The Android-system sentinels: picks that mean "use the OS engine" rather
/// than a downloaded model. They are kept out of [recognitionModels] and
/// [speechModels], and their file fields are empty since `isNative` routes away
/// before the sherpa config is built.
final nativeRecognition = RecognitionModel(
  id: "android-recognition",
  name: "Android system",
  engine: VoiceEngine.androidRecognition,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  tokens: "",
  downloads: [],
);

final nativeSpeech = SpeechModel(
  id: "android-speech",
  name: "Android system",
  engine: VoiceEngine.androidSpeech,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  model: "",
  tokens: "",
  lexicons: [],
  rules: "",
  downloads: [],
);

/// iOS's, the same idea over Apple's engines: recognition is the Speech
/// framework asked on-device and synthesis is the system's own voice, both
/// probed at startup. Nothing here is downloaded, which is why iOS draws
/// neither list.
final iosRecognition = RecognitionModel(
  id: "ios-recognition",
  name: "iOS system",
  engine: VoiceEngine.iosRecognition,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  tokens: "",
  downloads: [],
);

final iosSpeech = SpeechModel(
  id: "ios-speech",
  name: "iOS system",
  engine: VoiceEngine.iosSpeech,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  model: "",
  tokens: "",
  lexicons: [],
  rules: "",
  downloads: [],
);

/// macOS's: the same two Apple engines, beside the downloaded catalog rather
/// than replacing it, the way Android's do.
final macosRecognition = RecognitionModel(
  id: "macos-recognition",
  name: "macOS system",
  engine: VoiceEngine.macosRecognition,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  tokens: "",
  downloads: [],
);

final macosSpeech = SpeechModel(
  id: "macos-speech",
  name: "macOS system",
  engine: VoiceEngine.macosSpeech,
  languages: Phrase((tr) => tr.catalog.systemLanguages),
  multilingual: false,
  model: "",
  tokens: "",
  lexicons: [],
  rules: "",
  downloads: [],
);

/// The engines that are a platform's own rather than sherpa's.
const _systemEngines = {
  VoiceEngine.androidRecognition,
  VoiceEngine.androidSpeech,
  VoiceEngine.iosRecognition,
  VoiceEngine.iosSpeech,
  VoiceEngine.macosRecognition,
  VoiceEngine.macosSpeech,
};

/// Every model, either kind, for looking one up by the id a setting holds —
/// which is why the sentinels are in here.
final voiceCatalog = <VoiceModel>[
  ...recognitionModels,
  ...speechModels,
  nativeRecognition,
  nativeSpeech,
  iosRecognition,
  iosSpeech,
  macosRecognition,
  macosSpeech,
];

/// The catalog model [id] names. Null where it names nothing, or something no
/// longer in the catalog.
VoiceModel? voiceModelById(String? id) {
  if (id == null) return null;
  for (final model in voiceCatalog) {
    if (model.id == id) return model;
  }
  return null;
}
