/// The voice models Entoli offers, as data: what each one is, what it costs to
/// fetch, and what its files are called once it is installed. `voice.dart` is
/// what runs them and `voice_model_store.dart` is what puts them on disk.
///
/// Sizes are the download's, exact, so the settings page can say what a row
/// will cost before anything is fetched.
library;

import "package:collection/collection.dart";

import "l10n/translation.dart";

/// A language a model, or the device's own engines, can be asked for: a
/// BCP-47 [tag] and the [name] the device or the catalog calls it by.
class VoiceLanguage {
  const VoiceLanguage({required this.tag, required this.name});

  final String tag;
  final String name;
}

/// What the voice language setting offers for a model: which languages the
/// user can choose, and whether leaving it unset lets the model hear which one
/// is spoken.
sealed class VoiceLanguageChoice {
  const VoiceLanguageChoice();
}

/// No field at all: a model of one language has nothing to choose, and one
/// that hears any (Whisper) takes none.
class NoVoiceLanguages extends VoiceLanguageChoice {
  const NoVoiceLanguages();
}

/// The device's own engines' languages, which the platform names.
class SystemVoiceLanguages extends VoiceLanguageChoice {
  const SystemVoiceLanguages();
}

/// Languages the field lists, one pickable each. [detects] is whether, with
/// none picked, it hears which one is spoken (TinyASR's tinylid) rather than
/// taking the device's.
class ListedVoiceLanguages extends VoiceLanguageChoice {
  const ListedVoiceLanguages(this.languages, {this.detects = false});

  final List<VoiceLanguage> languages;
  final bool detects;
}

sealed class VoiceDownload {
  const VoiceDownload({required this.url, required this.bytes});

  final String url;

  /// What the server will send: the downloader believes `Content-Length` when
  /// it gets one, and this is what the row says beforehand.
  final int bytes;

  String get _kind;

  Map<String, Object?> toJson() => {"kind": _kind, "url": url, "bytes": bytes};

  static VoiceDownload fromJson(Map<String, Object?> json) {
    final url = json["url"] as String, bytes = json["bytes"] as int;
    return switch (json["kind"]) {
      "file" => VoiceFile(url: url, bytes: bytes),
      "archive" => VoiceArchive(url: url, bytes: bytes),
      "gzip" => VoiceGzip(url: url, bytes: bytes),
      final kind => throw FormatException("no download kind $kind"),
    };
  }
}

/// Saved under the model's own directory. Recognition models are two to four of
/// these, straight off HuggingFace — which skips the fp32 copies the release
/// tarballs carry beside the int8 ones.
class VoiceFile extends VoiceDownload {
  const VoiceFile({required super.url, required super.bytes});

  @override
  String get _kind => "file";

  /// Derived rather than given: a name that disagreed with its URL would be a
  /// model installed under something the engine cannot find.
  String get path => url.split("/").last;
}

/// A `.tar.bz2` unpacked into the model's directory. Every entry's first path
/// segment is dropped: these archives hold one top-level directory named after
/// the model.
class VoiceArchive extends VoiceDownload {
  const VoiceArchive({required super.url, required super.bytes});

  @override
  String get _kind => "archive";
}

/// A `.gz` saved gunzipped, under its name without the `.gz`: TinyASR loads an
/// uncompressed `.tzf` and publishes only gzipped ones.
class VoiceGzip extends VoiceDownload {
  const VoiceGzip({required super.url, required super.bytes});

  @override
  String get _kind => "gzip";

  String get path {
    final name = url.split("/").last;
    return name.substring(0, name.length - ".gz".length);
  }
}

/// Which engine runs a model: a sherpa-onnx family, TinyASR, MLX on iOS, or
/// one of the system engines, routed to a platform channel rather than the
/// onnx adapter.
enum VoiceEngine {
  whisper,
  moonshine,
  senseVoice,
  tinyasr,
  vits,
  kokoro,
  kitten,
  mlxWhisper,
  mlxPocket,
  androidRecognition,
  androidSpeech,
  iosRecognition,
  iosSpeech,
  macosRecognition,
  macosSpeech,
}

/// A model's facts, and what a store records beside its files (`toJson`): an
/// installed model is read back from that record, so one the catalog drops
/// still runs. The catalog's translated [note] and [languages] are not
/// recorded, being prose; a record-only row says [languages] from
/// [languageCodes].
sealed class VoiceModel {
  const VoiceModel({
    required this.id,
    required this.name,
    required this.engine,
    required this.multilingual,
    required this.downloads,
    this.languageCodes,
    this._languages,
    this.note,
    this.parameters,
    this.licence,
  });

  /// Stable, and the name of the directory it installs into: renaming one
  /// orphans what a user already downloaded.
  final String id;

  final String name;
  final VoiceEngine engine;

  /// What it hears or speaks, as BCP-47 codes; null for one that hears any
  /// (Whisper).
  final List<String>? languageCodes;

  /// The catalog's own words for [languageCodes], where it has some.
  final Phrase? _languages;

  /// What it hears or speaks, as prose: the catalog's words, or the endonyms
  /// of [languageCodes] once per language.
  Phrase get languages =>
      _languages ??
      switch (languageCodes) {
        null => Phrase((tr) => tr.catalog.languages99),
        final codes => Verbatim(tinyAsrNames(codes)),
      };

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

  /// Roughly what it holds in memory once loaded: onnxruntime keeps the
  /// weights and an arena about their size beside them. An estimate, for
  /// keeping a phone under the limit it ends an app at; a system engine's
  /// memory is not this app's.
  int get memory => isNative ? 0 : bytes * 2;

  /// Whether this is one of the system sentinels: a pick that means "use the OS
  /// engine" rather than a downloaded model.
  bool get isNative => _systemEngines.contains(engine);

  /// Which of [voiceFolders] it installs into.
  String get folder;

  /// Files an install from before the engine wanted them may lack, which
  /// makes it one to fetch again.
  Iterable<String> get requires => const [];

  /// Which languages the voice language field offers for this model: the
  /// device's for a system engine, and none for a downloaded one unless it
  /// says otherwise.
  VoiceLanguageChoice get voiceLanguages =>
      isNative ? const SystemVoiceLanguages() : const NoVoiceLanguages();

  Map<String, Object?> toJson() => {
    "id": id,
    "name": name,
    "engine": engine.name,
    "multilingual": multilingual,
    "languages": ?languageCodes,
    "parameters": ?parameters,
    "licence": ?licence,
    "downloads": [for (final d in downloads) d.toJson()],
  };

  /// A record read back; the engine says which kind. Throws where [json] is
  /// not one, and a system sentinel never is: nothing of it is downloaded.
  static VoiceModel fromJson(Map<String, Object?> json) {
    final engine = VoiceEngine.values.byName(json["engine"] as String);
    final id = json["id"] as String, name = json["name"] as String;
    final multilingual = json["multilingual"] as bool;
    final codes = switch (json["languages"]) {
      final List<Object?> list => List<String>.from(list),
      _ => null,
    };
    final parameters = json["parameters"] as String?;
    final licence = json["licence"] as String?;
    final downloads = [
      for (final d in json["downloads"] as List)
        VoiceDownload.fromJson((d as Map).cast()),
    ];
    String? file(String key) => json[key] as String?;
    return switch (engine) {
      VoiceEngine.tinyasr => switch (json["pack"]) {
        final String pack => TinyAsrPack(
          pack,
          bytes: downloads.first.bytes,
          languages: codes,
        ),
        _ when id == tinyAsrModelId => tinyAsrLid,
        _ => throw const FormatException("a TinyASR record names no pack"),
      },
      VoiceEngine.whisper ||
      VoiceEngine.moonshine ||
      VoiceEngine.senseVoice => RecognitionModel(
        id: id,
        name: name,
        engine: engine,
        multilingual: multilingual,
        languageCodes: codes,
        parameters: parameters,
        licence: licence,
        downloads: downloads,
        tokens: json["tokens"] as String,
        model: file("model"),
        encoder: file("encoder"),
        decoder: file("decoder"),
        preprocessor: file("preprocessor"),
        uncachedDecoder: file("uncachedDecoder"),
        cachedDecoder: file("cachedDecoder"),
      ),
      VoiceEngine.vits ||
      VoiceEngine.kokoro ||
      VoiceEngine.kitten => SpeechModel(
        id: id,
        name: name,
        engine: engine,
        multilingual: multilingual,
        languageCodes: codes,
        parameters: parameters,
        licence: licence,
        downloads: downloads,
        model: json["model"] as String,
        tokens: json["tokens"] as String,
        voices: file("voices"),
        lexicons: List<String>.from(json["lexicons"] as List),
        rules: json["rules"] as String,
        speakers: json["speakers"] as int,
        speakerNames: List<String>.from(json["speakerNames"] as List? ?? []),
      ),
      VoiceEngine.mlxWhisper => MlxRecognitionModel(
        id: id,
        name: name,
        engine: engine,
        multilingual: multilingual,
        languageCodes: codes,
        parameters: parameters,
        licence: licence,
        downloads: downloads,
      ),
      VoiceEngine.mlxPocket => MlxSpeechModel(
        id: id,
        name: name,
        engine: engine,
        multilingual: multilingual,
        languageCodes: codes,
        parameters: parameters,
        licence: licence,
        downloads: downloads,
      ),
      _ => throw FormatException("$engine is the system's, never recorded"),
    };
  }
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
    required super.multilingual,
    required super.downloads,
    required this.tokens,
    super.languageCodes,
    super.languages,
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

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    "tokens": tokens,
    "model": ?model,
    "encoder": ?encoder,
    "decoder": ?decoder,
    "preprocessor": ?preprocessor,
    "uncachedDecoder": ?uncachedDecoder,
    "cachedDecoder": ?cachedDecoder,
  };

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

/// A TinyASR language pack: one `.tzf` for a group of languages, of which a
/// recognition takes exactly one. A pack is what is downloaded and recorded, in
/// a directory of its own; [TinyAsrModel] is the model the backend and the
/// pickers see, built over whichever packs are installed.
///
/// [codes] are the languages the file itself names (TZF3's text settings),
/// which include script variants and dialects the pack's name does not
/// (`uz-Cyrl`, `no-Nynorsk`, `ar-EG`); a pack the catalog does not list falls
/// back to its name split.
class TinyAsrPack extends RecognitionModel {
  factory TinyAsrPack(
    String pack, {
    required int bytes,
    Iterable<String>? languages,
  }) {
    final codes = List<String>.unmodifiable(languages ?? pack.split("-"));
    return TinyAsrPack._(pack, bytes, codes);
  }

  TinyAsrPack._(this.pack, int bytes, List<String> codes)
    : super(
        id: "tinyasr-$pack",
        name: "TinyASR $pack",
        engine: VoiceEngine.tinyasr,
        languageCodes: codes,
        multilingual: tinyAsrManyLanguages(codes),
        licence: "Apache-2.0",
        tokens: "",
        downloads: [
          VoiceGzip(url: "$_tinyAsr/models/$pack.tzf.gz", bytes: bytes),
        ],
      );

  final String pack;

  /// The languages the pack hears, as its `.tzf` declares them.
  List<String> get codes => languageCodes!;

  /// The rest is the pack's name and the pinned release's.
  @override
  Map<String, Object?> toJson() => {...super.toJson(), "pack": pack};

  /// The download's own name, so the engine opens what the store wrote.
  String get file => (downloads.first as VoiceGzip).path;

  /// The pack file is what the worker opens, so a directory without it is not
  /// an install.
  @override
  Iterable<String> get requires => [file];

  @override
  late final Phrase languages = Verbatim(tinyAsrNames(codes));

  /// [code]'s language without its script or dialect subtag: `uz-Cyrl` is `uz`.
  static String base(String code) => code.split("-").first.split("_").first;

  /// What [code] calls itself, or [code] where the table has no entry.
  static String endonym(String code) =>
      _endonyms[code] ?? _endonyms[base(code)] ?? code;

  /// Which of [codes] to recognize [tag] (BCP-47, or a POSIX locale such as
  /// `en_US.UTF-8`) in: the same code, then one of its language sharing a
  /// subtag (`uz-Cyrl` for `uz-Cyrl-UZ`), then its language's first. Null
  /// where the pack has none of it.
  static String? languageFor(String? tag, List<String> codes) {
    if (tag == null) return null;
    String norm(String code) => code.toLowerCase().replaceAll("_", "-");
    final asked = norm(tag.split(".").first);
    final parts = asked.split("-");
    String primary(String code) {
      final language = base(code).toLowerCase();
      return _sameLanguage[language] ?? language;
    }

    final lang = primary(asked);
    final same = [
      for (final code in codes)
        if (primary(code) == lang) code,
    ];
    return same.firstWhereOrNull((c) => norm(c) == asked) ??
        same.firstWhereOrNull(
          (c) => norm(c).split("-").skip(1).any(parts.contains),
        ) ??
        same.firstOrNull;
  }

  /// Norwegian is asked for as either written standard.
  static const _sameLanguage = {"nb": "no", "nn": "no"};
}

/// The languages [codes] cover, once each, as their base codes.
Iterable<String> tinyAsrBase(Iterable<String> codes) => {
  for (final code in codes) TinyAsrPack.base(code),
};

/// The languages [codes] cover, as their own names, once per language.
String tinyAsrNames(Iterable<String> codes) =>
    tinyAsrBase(codes).map(TinyAsrPack.endonym).join(", ");

/// Whether [codes] name more than one language. A script variant or dialect is
/// its language: tinylid knows no variants, so one language has no detection.
bool tinyAsrManyLanguages(Iterable<String> codes) =>
    tinyAsrBase(codes).length > 1;

/// The pack to hear [tag] in, from the installed [packs]: a one-language pack
/// first, then one whose first language matches, then any pack that covers it.
/// Null where none does.
TinyAsrPack? tinyAsrPackFor(String? tag, Iterable<TinyAsrPack> packs) {
  if (tag == null) return null;
  TinyAsrPack? primary, any;
  for (final pack in packs) {
    final code = TinyAsrPack.languageFor(tag, pack.codes);
    if (code == null) continue;
    if (pack.codes.length == 1) return pack;
    if (pack.codes.first == code) {
      primary ??= pack;
    } else {
      any ??= pack;
    }
  }
  return primary ?? any;
}

/// [packs] in catalog order, with any the catalog no longer lists last.
List<TinyAsrPack> tinyAsrPacksInOrder(Iterable<TinyAsrPack> packs) {
  final byId = {for (final pack in packs) pack.id: pack};
  return [
    for (final pack in tinyAsrPacks) ?byId.remove(pack.id),
    ...byId.values,
  ];
}

/// TinyASR's id as the model the backend and the pickers see; the packs are
/// downloads under it, never ids of their own.
const tinyAsrModelId = "tinyasr";

/// The one model instance standing for TinyASR's shared file: no packs, and a
/// directory of its own holding tinylid.
final tinyAsrLid = TinyAsrModel(const []);

/// TinyASR as a model: one engine over whichever language packs are installed.
/// Its directory holds tinylid, the spoken-language identifier every pack
/// shares: the model's own download, fetched with the first pack and deleted
/// with the last. The packs are downloads, not models the backend serves; the
/// language field lists the languages they declare, and with none chosen the
/// worker runs tinylid over all of them.
class TinyAsrModel extends RecognitionModel {
  factory TinyAsrModel(List<TinyAsrPack> packs, {bool hasLid = false}) =>
      TinyAsrModel._(packs, tinyAsrCodesOf(packs), hasLid);

  TinyAsrModel._(this.packs, List<String> codes, this.hasLid)
    : super(
        id: tinyAsrModelId,
        name: "TinyASR",
        engine: VoiceEngine.tinyasr,
        multilingual: packs.any((p) => p.multilingual),
        languageCodes: codes,
        languages: packs.isEmpty
            ? Phrase((tr) => tr.catalog.languagePacks(n: tinyAsrPacks.length))
            : null,
        note: Phrase((tr) => tr.catalog.hearsOneLanguageAtATime),
        licence: "Apache-2.0",
        tokens: "",
        downloads: const [lidDownload],
      );

  /// The packs installed on this device, in catalog order.
  final List<TinyAsrPack> packs;

  /// Whether tinylid is installed: with no language chosen it hears which of
  /// the packs' languages is spoken.
  final bool hasLid;

  /// tinylid, about 4 MB beside the packs rather than in every build.
  static const lidDownload = VoiceGzip(
    url: "$_tinyAsr/models/tinylid.bin.gz",
    bytes: 3877996,
  );

  /// What [lidDownload] lands as, in the model's own directory.
  static String get lidFile => lidDownload.path;

  /// tinylid and the largest pack: the worker holds one pack at a time.
  @override
  int get memory => super.memory + (packs.map((p) => p.memory).maxOrNull ?? 0);

  @override
  Iterable<String> get requires => [lidFile];

  @override
  late final VoiceLanguageChoice voiceLanguages = () {
    final codes = languageCodes!;
    if (codes.length <= 1) return const NoVoiceLanguages();
    // One language's script variants and dialects are not a choice tinylid
    // can hear: it knows no variants, so with one language there is no Detect.
    return ListedVoiceLanguages([
      for (final code in codes)
        VoiceLanguage(tag: code, name: TinyAsrPack.endonym(code)),
    ], detects: hasLid && tinyAsrManyLanguages(codes));
  }();
}

/// Every language [packs] cover between them, once each, in their order.
List<String> tinyAsrCodesOf(Iterable<TinyAsrPack> packs) {
  final codes = <String>{};
  for (final pack in packs) {
    codes.addAll(pack.codes);
  }
  return codes.toList();
}

class SpeechModel extends VoiceModel {
  const SpeechModel({
    required super.id,
    required super.name,
    required super.engine,
    required super.multilingual,
    required super.downloads,
    required this.model,
    required this.tokens,
    super.languageCodes,
    super.languages,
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

  /// One name per speaker, in [speakers] order; empty where the model gives
  /// them no names.
  final List<String> speakerNames;

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    "model": model,
    "tokens": tokens,
    "voices": ?voices,
    "lexicons": lexicons,
    "rules": rules,
    "speakers": speakers,
    if (speakerNames.isNotEmpty) "speakerNames": speakerNames,
  };
}

/// A recognizer MLX runs on iOS: a Hugging Face checkpoint whose directory
/// mlx-audio-swift loads whole, so none of sherpa's file fields apply.
class MlxRecognitionModel extends RecognitionModel {
  const MlxRecognitionModel({
    required super.id,
    required super.name,
    required super.engine,
    required super.multilingual,
    required super.downloads,
    super.languageCodes,
    super.languages,
    super.note,
    super.parameters,
    super.licence,
  }) : super(tokens: "");
}

/// A voice MLX runs on iOS, loaded by directory like [MlxRecognitionModel].
/// One speaker: the checkpoint's default voice.
class MlxSpeechModel extends SpeechModel {
  const MlxSpeechModel({
    required super.id,
    required super.name,
    required super.engine,
    required super.multilingual,
    required super.downloads,
    super.languageCodes,
    super.languages,
    super.note,
    super.parameters,
    super.licence,
  }) : super(model: "", tokens: "", lexicons: const [], rules: "");

  @override
  Iterable<String> get requires => const [];
}

const _hf = "https://huggingface.co";
const _release =
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models";

/// Pinned: a pack's format is versioned against the library, whose
/// release (`tool/tinyasr/AGENTS.md`) is tagged with that version.
const _tinyAsr =
    "$_hf/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239";
const _whisperSmall = "$_hf/csukuangfj/sherpa-onnx-whisper-small/resolve/main";

/// Every TinyASR language pack, by name with the default first; sizes are the
/// gzipped files', from the Hugging Face tree at the pinned revision, and
/// `languages` are the codes the `.tzf` header declares where they say more
/// than the pack's name does (its script variants and dialects).
final tinyAsrPacks = [
  TinyAsrPack("en-ru-uk", bytes: 33400935),
  TinyAsrPack("am", bytes: 36730123),
  TinyAsrPack(
    "ar",
    bytes: 31288180,
    languages: [
      "ar",
      "ar-EG",
      "ar-Levantine",
      "ar-Gulf",
      "ar-IQ",
      "ar-MA",
      "ar-DZ",
      "ar-TN",
      "ar-LY",
      "ar-SD",
      "ar-YE",
      "ar-MR",
    ],
  ),
  TinyAsrPack("be", bytes: 36771925),
  TinyAsrPack(
    "bg-sr-hr-bs-sl-mk",
    bytes: 36792910,
    languages: ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"],
  ),
  TinyAsrPack("bn", bytes: 35834382),
  TinyAsrPack("el", bytes: 35845004),
  TinyAsrPack("en-es-it-pt", bytes: 32201841),
  TinyAsrPack("en-fa", bytes: 30111631),
  TinyAsrPack("en-km", bytes: 30127841),
  TinyAsrPack("fa", bytes: 35815690),
  TinyAsrPack("fr-de", bytes: 32274593),
  TinyAsrPack("gu-bn-pa-si-or-as", bytes: 38290793),
  TinyAsrPack("he", bytes: 37799563),
  TinyAsrPack(
    "hi-mr-ur",
    bytes: 31845582,
    languages: ["hi", "hi-Deva", "mr", "mr-Deva", "ur"],
  ),
  TinyAsrPack("hu-fi-et", bytes: 37774766),
  TinyAsrPack("id-ms", bytes: 31307736),
  TinyAsrPack("ja", bytes: 38764152, languages: ["ja", "ja-Hira", "ja-Kana"]),
  TinyAsrPack("ka-hy", bytes: 36813389),
  TinyAsrPack("kk-ky", bytes: 37766858),
  TinyAsrPack("ko", bytes: 37771646),
  TinyAsrPack("ku", bytes: 36787158, languages: ["ku-Kurmanji", "ku-Sorani"]),
  TinyAsrPack("lt-lv", bytes: 36807639),
  TinyAsrPack("mn", bytes: 36715471),
  TinyAsrPack("my", bytes: 35838550),
  TinyAsrPack(
    "nl-sv-no-da-is-af",
    bytes: 38278216,
    languages: ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"],
  ),
  TinyAsrPack("pl-cs-sk", bytes: 31813763),
  TinyAsrPack("ro-sq", bytes: 36809390),
  TinyAsrPack("ta-te-kn-ml", bytes: 38749394),
  TinyAsrPack("tg", bytes: 36742394),
  TinyAsrPack("th-lo", bytes: 36804870),
  TinyAsrPack("tk", bytes: 36778359),
  TinyAsrPack("tr-az", bytes: 31313496),
  TinyAsrPack("tt-ba", bytes: 37754681),
  TinyAsrPack(
    "uz",
    bytes: 34192838,
    languages: ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"],
  ),
  TinyAsrPack("vi", bytes: 36794068),
  TinyAsrPack("yue", bytes: 39728127),
  TinyAsrPack("zh", bytes: 37248428, languages: ["zh-Hans", "zh-Hant"]),
];

/// Each code's language in its own words, so a pack's row needs no
/// translation.
const _endonyms = {
  "af": "Afrikaans",
  "am": "አማርኛ",
  "ar": "العربية",
  "as": "অসমীয়া",
  "az": "Azərbaycanca",
  "ba": "Башҡортса",
  "be": "Беларуская",
  "bg": "Български",
  "bn": "বাংলা",
  "bs": "Bosanski",
  "cs": "Čeština",
  "da": "Dansk",
  "de": "Deutsch",
  "el": "Ελληνικά",
  "en": "English",
  "es": "Español",
  "et": "Eesti",
  "fa": "فارسی",
  "fi": "Suomi",
  "fr": "Français",
  "gu": "ગુજરાતી",
  "he": "עברית",
  "hi": "हिन्दी",
  "hr": "Hrvatski",
  "hu": "Magyar",
  "hy": "Հայերեն",
  "id": "Bahasa Indonesia",
  "is": "Íslenska",
  "it": "Italiano",
  "ja": "日本語",
  "ka": "ქართული",
  "kk": "Қазақша",
  "km": "ខ្មែរ",
  "kn": "ಕನ್ನಡ",
  "ko": "한국어",
  "ku": "Kurdî",
  "ky": "Кыргызча",
  "lo": "ລາວ",
  "lt": "Lietuvių",
  "lv": "Latviešu",
  "mk": "Македонски",
  "ml": "മലയാളം",
  "mn": "Монгол",
  "mr": "मराठी",
  "ms": "Bahasa Melayu",
  "my": "မြန်မာ",
  "nl": "Nederlands",
  "no": "Norsk",
  "or": "ଓଡ଼ିଆ",
  "pa": "ਪੰਜਾਬੀ",
  "pl": "Polski",
  "pt": "Português",
  "ro": "Română",
  "ru": "Русский",
  "si": "සිංහල",
  "sk": "Slovenčina",
  "sl": "Slovenščina",
  "sq": "Shqip",
  "sr": "Српски",
  "sv": "Svenska",
  "ta": "தமிழ்",
  "te": "తెలుగు",
  "tg": "Тоҷикӣ",
  "th": "ไทย",
  "tk": "Türkmençe",
  "tr": "Türkçe",
  "tt": "Татарча",
  "uk": "Українська",
  "ur": "اردو",
  "uz": "Oʻzbekcha",
  "vi": "Tiếng Việt",
  "yue": "粵語",
  "zh": "中文",
  // Variants a pack declares besides its base languages: dialects and scripts
  // tinylid cannot tell apart but a user can pick.
  "ar-EG": "مصري",
  "ar-Levantine": "شامي",
  "ar-Gulf": "خليجي",
  "ar-IQ": "عراقي",
  "ar-MA": "مغربي",
  "ar-DZ": "جزائري",
  "ar-TN": "تونسي",
  "ar-LY": "ليبي",
  "ar-SD": "سوداني",
  "ar-YE": "يمني",
  "ar-MR": "موريتاني",
  "hi-Deva": "हिन्दी (देवनागरी)",
  "mr-Deva": "मराठी (देवनागरी)",
  "ja-Hira": "日本語 (ひらがな)",
  "ja-Kana": "日本語 (カタカナ)",
  "ku-Kurmanji": "Kurmancî",
  "ku-Sorani": "سۆرانی",
  "no-Bokmål": "Norsk bokmål",
  "no-Nynorsk": "Norsk nynorsk",
  "sr_latn": "Srpski (latinica)",
  "uz-Latn": "Oʻzbekcha (lotin)",
  "uz-Latin-Russian": "Oʻzbekcha (aralash)",
  "uz-Cyrl": "Ўзбекча (кирилл)",
  "zh-Hans": "简体中文",
  "zh-Hant": "繁體中文",
};

/// What listens: TinyASR, over whichever of its [tinyAsrPacks] are installed,
/// with Whisper small for the languages no pack has and for speech that mixes
/// them.
final recognitionModels = <RecognitionModel>[
  tinyAsrLid,
  RecognitionModel(
    id: "whisper-small",
    name: "Whisper small",
    engine: VoiceEngine.whisper,
    multilingual: true,
    note: Phrase((tr) => tr.catalog.whisperSmallFallback),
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
  MlxRecognitionModel(
    id: "mlx-whisper-large-v3-turbo",
    name: "Whisper large v3 turbo",
    engine: VoiceEngine.mlxWhisper,
    multilingual: true,
    parameters: "809M",
    licence: "MIT",
    downloads: [
      VoiceFile(url: "$_mlxWhisperTurbo/config.json", bytes: 341),
      VoiceFile(url: "$_mlxWhisperTurbo/model.safetensors", bytes: 463462982),
      // The mlx-community repo ships weights only; without these beside them
      // mlx-audio-swift fetches openai's at load time.
      VoiceFile(url: "$_openaiWhisperTurbo/tokenizer.json", bytes: 2710337),
      VoiceFile(
        url: "$_openaiWhisperTurbo/tokenizer_config.json",
        bytes: 282843,
      ),
      VoiceFile(
        url: "$_openaiWhisperTurbo/generation_config.json",
        bytes: 3772,
      ),
    ],
  ),
];

/// Pinned: mlx-audio-swift reads these by name, and a repo's `main` can move
/// to a layout its pinned release does not know.
const _mlxWhisperTurbo =
    "$_hf/mlx-community/whisper-large-v3-turbo-4bit/resolve/0f058d38170d183f9fdee07908f5b515d91793a8";
const _openaiWhisperTurbo =
    "$_hf/openai/whisper-large-v3-turbo/resolve/41f01f3fe87f28c78e2fbf8b568835947dd65ed9";
const _phonon =
    "$_hf/gradium/phonon-31m-en/resolve/a924866d9e6e2ad91fc3c797d3ef28587f021026";

const _whisperTiny = "$_hf/csukuangfj/sherpa-onnx-whisper-tiny/resolve/main";
const _whisperBase = "$_hf/csukuangfj/sherpa-onnx-whisper-base/resolve/main";
const _moonshineTiny =
    "$_hf/csukuangfj/sherpa-onnx-moonshine-tiny-en-int8/resolve/main";
const _senseVoice =
    "$_hf/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main";

/// The catalog's model [id], else a TinyASR pack's, else a [legacyVoiceModels]
/// entry. Packs are looked up here and not in [voiceCatalog]: they are
/// downloads the catalog's TinyASR model is built from, never picks of their
/// own, but records and unrecorded directories still name them.
VoiceModel? catalogOrLegacyVoiceModel(String id) =>
    voiceModelById(id) ??
    tinyAsrPackById(id) ??
    legacyVoiceModels.firstWhereOrNull((m) => m.id == id);

/// The TinyASR pack a record's id names, or null where it names none.
TinyAsrPack? tinyAsrPackById(String id) =>
    tinyAsrPacks.firstWhereOrNull((p) => p.id == id);

/// Models no longer offered, only to describe a download made before
/// `model.json` records, which is then recorded and runs from its record.
/// Delete a release or two after records shipped.
final legacyVoiceModels = <RecognitionModel>[
  RecognitionModel(
    id: "whisper-base",
    name: "Whisper base",
    engine: VoiceEngine.whisper,
    multilingual: true,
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
    id: "whisper-tiny",
    name: "Whisper tiny",
    engine: VoiceEngine.whisper,
    multilingual: true,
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
    id: "sense-voice",
    name: "SenseVoice small",
    engine: VoiceEngine.senseVoice,
    languageCodes: ["zh", "en", "ja", "ko", "yue"],
    multilingual: true,
    model: "model.int8.onnx",
    tokens: "tokens.txt",
    downloads: [
      VoiceFile(url: "$_senseVoice/model.int8.onnx", bytes: 239233841),
      VoiceFile(url: "$_senseVoice/tokens.txt", bytes: 315894),
    ],
  ),
  RecognitionModel(
    id: "moonshine-tiny-en",
    name: "Moonshine tiny",
    engine: VoiceEngine.moonshine,
    languageCodes: ["en"],
    languages: Phrase((tr) => tr.catalog.englishLanguage),
    multilingual: false,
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
    languageCodes: ["en"],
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
    languageCodes: ["en"],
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
    languageCodes: ["en", "zh"],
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
  MlxSpeechModel(
    id: "mlx-phonon-31m-en",
    name: "Phonon",
    engine: VoiceEngine.mlxPocket,
    languageCodes: ["en"],
    languages: Phrase((tr) => tr.catalog.englishLanguage),
    multilingual: false,
    parameters: "31M",
    licence: "Apache-2.0",
    downloads: [
      VoiceFile(url: "$_phonon/config.json", bytes: 4634),
      VoiceFile(url: "$_phonon/model.safetensors", bytes: 102823920),
      VoiceFile(url: "$_phonon/default-voice.safetensors", bytes: 256136),
      VoiceFile(url: "$_phonon/tokenizer.model", bytes: 65045),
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
/// probed at startup.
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

/// The engines sherpa-onnx runs, which every build with the catalog carries.
const sherpaEngines = {
  VoiceEngine.whisper,
  VoiceEngine.moonshine,
  VoiceEngine.senseVoice,
  VoiceEngine.vits,
  VoiceEngine.kokoro,
  VoiceEngine.kitten,
};

/// The engines MLX runs, which only an iOS build whose handshake says MLX
/// loads offers.
const mlxEngines = {VoiceEngine.mlxWhisper, VoiceEngine.mlxPocket};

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
