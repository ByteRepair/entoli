import "dart:isolate";
import "dart:typed_data";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_tinyasr/entoli_tinyasr.dart";
import "package:path/path.dart" as p;

/// TinyASR's listening half, in the protocol `WorkerListener` speaks: windows
/// in, a turn out each time the end-of-turn head says the sentence ended.
/// The VAD is TinyASR's own, run on the bundled Silero. Its arguments are the
/// library's path, the `.tzf`, that Silero, the voice language (null where
/// unset), the device's locale, and tinylid's path (null for a pack of one).
const tinyAsrWorker = WorkerKind("tinyasr-listen", _tinyAsrWorker);

void _tinyAsrWorker((SendPort, List<Object?>) init) async {
  final (reply, argument) = init;
  final port = ReceivePort();
  // First, so arguments that do not unpack fail the start rather than hang it.
  reply.send(port.sendPort);

  var pack = "TinyASR";
  _Recognition? recognition;
  try {
    final [
      library as String,
      tzf as String,
      vad as String,
      asked as String?,
      locale as String,
      lid as String?,
    ] = argument;
    pack = "TinyASR (${p.basename(tzf)})";
    recognition = _Recognition.load(library, tzf, vad, asked, locale, lid);
  } catch (e) {
    reply.send(["failed", "$pack: $e"]);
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
    reply.send(["failed", "$pack: $e"]);
  }
  recognition?.free();
  port.close();
  reply.send(["closed"]);
}

/// A loaded pack hearing one session at a time, each in the voice language
/// or, where none is set and the pack has several, the one tinylid hears.
class _Recognition {
  _Recognition._(this._models, this._lid, this._fixed, this._fallback) {
    _begin();
  }

  factory _Recognition.load(
    String library,
    String tzf,
    String vad,
    String? asked,
    String locale,
    String? lidPath,
  ) {
    final lib = TinyAsrLibrary.open(library);
    final models = lib.load(tzf, vad, threads: 2);
    final languages = models.languages;
    if (asked == null && lidPath != null && languages.length > 1) {
      try {
        final lid = lib.lid(lidPath, vad, threads: 2);
        final fallback =
            TinyAsrModel.languageFor(locale, languages) ?? languages.first;
        return _Recognition._(models, lid, null, fallback);
      } catch (e) {
        logFailure("voice", "tinylid would not load, hearing $locale: $e");
      }
    }
    return _Recognition._(
      models,
      null,
      languageIn(languages, asked ?? locale),
      "",
    );
  }

  final TinyAsrModels _models;
  final TinyLid? _lid;

  /// The language every session is heard in; null where each detects its own.
  final String? _fixed;

  /// Where a session held no speech for tinylid to hear.
  final String _fallback;

  final _turns = TinyAsrTurns();
  TinyAsrSession? _session;
  TinyAsrDetection? _detection;

  void _begin() {
    if (_fixed case final language?) {
      _session = _models.session(language);
    } else {
      final languages = _models.languages;
      _detection = TinyAsrDetection((audio) => _lid!.detect(audio, languages));
    }
  }

  List<String> push(Float32List frame) {
    if (_session case final live?) return _feed(live, [frame]);
    if (_detection!.add(frame) case (:final language, :final held)) {
      _detection = null;
      return _feed(_session = _models.session(language), held);
    }
    return const [];
  }

  /// The session ended, and a fresh one begun: the API does not promise a
  /// push after finish, and the loaded models are what is costly.
  List<String> flush() {
    final heard = <String>[];
    var live = _session;
    if (live == null) {
      final (:language, :held) = _detection!.settle();
      if (held.isNotEmpty) {
        live = _models.session(language ?? _fallback);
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

  List<String> _feed(TinyAsrSession live, List<Float32List> frames) => [
    for (final frame in frames)
      ..._turns.add(
        live.push(frame),
        seconds: frame.length / TinyAsrSession.sampleRate,
      ),
  ];

  void free() {
    _session?.free();
    _lid?.free();
    _models.free();
  }
}

/// Which of the loaded pack's [languages] to hear [asked] in: the match, or
/// its first where it has none, logged.
String languageIn(List<String> languages, String asked) {
  if (TinyAsrModel.languageFor(asked, languages) case final code?) return code;
  logFailure("voice", "TinyASR pack has no $asked; hearing ${languages.first}");
  return languages.first;
}
