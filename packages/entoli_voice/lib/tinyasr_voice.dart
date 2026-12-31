import "dart:isolate";
import "dart:typed_data";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_tinyasr/entoli_tinyasr.dart";

/// TinyASR's listening half, in the protocol `WorkerListener` speaks: windows
/// in, a turn out each time the end-of-turn head says the sentence ended.
/// The VAD is TinyASR's own, run on the bundled Silero. Its arguments are the
/// library's path, the installed packs as `[code, tzf]` pairs, that Silero,
/// the voice language (null where unset), the device's locale, and tinylid's
/// path (null where no installed pack carries it).
const tinyAsrWorker = WorkerKind("tinyasr-listen", _tinyAsrWorker);

void _tinyAsrWorker((SendPort, List<Object?>) init) async {
  final (reply, argument) = init;
  final port = ReceivePort();
  // First, so arguments that do not unpack fail the start rather than hang it.
  reply.send(port.sendPort);

  const name = "TinyASR";
  _Recognition? recognition;
  try {
    final [
      library as String,
      entries as List<Object?>,
      vad as String,
      asked as String?,
      locale as String,
      lid as String?,
    ] = argument;
    final packs = [
      for (final entry in entries)
        if (entry case [final String code, final String file])
          (code: code, file: file),
    ];
    recognition = _Recognition.load(library, packs, vad, asked, locale, lid);
  } catch (e) {
    reply.send(["failed", "$name: $e"]);
  }

  void say(Iterable<String> heard) {
    for (final text in heard) {
      reply.send(["heard", text]);
    }
  }

  try {
    await for (final message in port) {
      if (message case ["close"]) break;
      final live = recognition;
      if (live == null) continue;
      if (message case ["audio", final Float32List frame]) {
        say(live.push(frame));
      } else if (message case ["flush"]) {
        say(live.flush());
        reply.send(["flushed"]);
      }
    }
  } catch (e) {
    // Uncaught, the isolate would die with nobody told and the pack loaded.
    reply.send(["failed", "$name: $e"]);
  }
  recognition?.free();
  port.close();
  reply.send(["closed"]);
}

/// One of the installed packs the worker can open, by its catalog code.
typedef _Pack = ({String code, String file});

/// The installed packs a session can hear in, each in the voice language or,
/// where none is set, the one tinylid hears. One pack is loaded at a time: a
/// second is loaded for the language detected, after the first is freed.
class _Recognition {
  _Recognition._(
    this._lib,
    this._packs,
    this._vad,
    this._locale,
    this._lidPath,
  );

  factory _Recognition.load(
    String library,
    List<_Pack> packs,
    String vad,
    String? asked,
    String locale,
    String? lidPath,
  ) {
    if (packs.isEmpty) throw StateError("no TinyASR pack is installed");
    final recognition = _Recognition._(
      TinyAsrLibrary.open(library),
      packs,
      vad,
      locale,
      lidPath,
    );
    recognition._start(asked);
    recognition._begin();
    return recognition;
  }

  final TinyAsrLibrary _lib;
  final List<_Pack> _packs;
  final String _vad;
  final String _locale;
  final String? _lidPath;

  /// The packs as catalog entries, for [tinyAsrPackFor] and the languages
  /// their names cover.
  late final List<TinyAsrPack> _models = [
    for (final pack in _packs) TinyAsrPack(pack.code, bytes: 0),
  ];

  /// Every language the installed packs name between them, once each.
  late final List<String> _languages = tinyAsrCodesOf(_models);

  late final Map<String, String> _files = {
    for (final pack in _packs) pack.code: pack.file,
  };

  TinyAsrModels? _modelsNow;
  String? _loaded;
  TinyLid? _lid;
  TinyAsrSession? _session;
  TinyAsrDetection? _detection;

  /// The language every session is heard in; null where each detects its own.
  String? _fixed;

  /// Where a session heard no speech for tinylid to choose from.
  late ({String pack, String language}) _fallback;

  void _start(String? asked) {
    _fallback = _fallbackFor(_locale);
    if (asked != null) {
      if (tinyAsrPackFor(asked, _models) case final pack?) {
        _loadPack(pack.pack);
        _fixed = languageIn(_modelsNow!.languages, asked);
        return;
      }
      logFailure(
        "voice",
        "TinyASR has no pack for $asked; hearing ${_fallback.language}",
      );
      _loadPack(_fallback.pack);
      _fixed = languageIn(_modelsNow!.languages, _locale);
      return;
    }
    if (_lidPath != null && _languages.length > 1) {
      try {
        _lid = _lib.lid(_lidPath, _vad, threads: 2);
        return;
      } catch (e) {
        logFailure(
          "voice",
          "tinylid would not load, hearing ${_fallback.language}: $e",
        );
      }
    }
    _loadPack(_fallback.pack);
    _fixed = languageIn(_modelsNow!.languages, _fallback.language);
  }

  ({String pack, String language}) _fallbackFor(String locale) {
    final pack = tinyAsrPackFor(locale, _models) ?? _models.first;
    final code =
        TinyAsrPack.languageFor(locale, pack.codes) ?? pack.codes.first;
    return (pack: pack.pack, language: code);
  }

  void _loadPack(String code) {
    if (_loaded == code) return;
    _session?.free();
    _session = null;
    _modelsNow?.free();
    final file = _files[code];
    if (file == null) throw StateError("TinyASR pack $code is not installed");
    _modelsNow = _lib.load(file, _vad, threads: 2);
    _loaded = code;
  }

  void _begin() {
    if (_fixed case final language?) {
      _session = _modelsNow!.session(language);
    } else {
      _detection = TinyAsrDetection((audio) => _lid!.detect(audio, _languages));
    }
  }

  List<String> push(Float32List frame) {
    if (_session case final live?) return _feed(live, [frame]);
    if (_detection!.add(frame) case (:final language, :final held)) {
      _detection = null;
      return _feed(_session = _sessionIn(language), held);
    }
    return const [];
  }

  /// The session ended, and a fresh one begun: the API does not promise a
  /// push after finish, and the loaded pack is what is costly.
  List<String> flush() {
    final heard = <String>[];
    var live = _session;
    if (live == null) {
      final (:language, :held) = _detection!.settle();
      if (held.isNotEmpty) {
        live = _session = _sessionIn(language);
        heard.addAll(_feed(live, held));
      }
    }
    if (live != null) {
      heard.addAll(_turns.add(live.finish()));
      live.free();
    }
    heard.addAll([?_turns.rest()]);
    _session = null;
    _detection = null;
    _begin();
    return heard;
  }

  TinyAsrSession _sessionIn(String? language) {
    if (language == null) {
      _loadPack(_fallback.pack);
      return _modelsNow!.session(
        languageIn(_modelsNow!.languages, _fallback.language),
      );
    }
    final pack = tinyAsrPackFor(language, _models) ?? _models.first;
    _loadPack(pack.pack);
    return _modelsNow!.session(languageIn(_modelsNow!.languages, language));
  }

  List<String> _feed(TinyAsrSession live, List<Float32List> frames) => [
    for (final frame in frames)
      ..._turns.add(
        live.push(frame),
        seconds: frame.length / TinyAsrSession.sampleRate,
      ),
  ];

  final _turns = TinyAsrTurns();

  void free() {
    _session?.free();
    _lid?.free();
    _modelsNow?.free();
  }
}

/// Which of the loaded pack's [languages] to hear [asked] in: the match, or
/// its first where it has none, logged.
String languageIn(List<String> languages, String asked) {
  if (TinyAsrPack.languageFor(asked, languages) case final code?) return code;
  logFailure("voice", "TinyASR pack has no $asked; hearing ${languages.first}");
  return languages.first;
}
