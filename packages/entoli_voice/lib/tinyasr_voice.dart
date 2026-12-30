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
/// library's path, the `.tzf`, that Silero and the language asked for.
const tinyAsrWorker = WorkerKind("tinyasr-listen", _tinyAsrWorker);

void _tinyAsrWorker((SendPort, List<Object?>) init) async {
  final (reply, argument) = init;
  final port = ReceivePort();
  // First, so arguments that do not unpack fail the start rather than hang it.
  reply.send(port.sendPort);

  var pack = "TinyASR";
  TinyAsrModels? models;
  TinyAsrSession? session;
  var language = "";
  try {
    final [library as String, tzf as String, vad as String, asked as String?] =
        argument;
    pack = "TinyASR (${p.basename(tzf)})";
    models = TinyAsrLibrary.open(library).load(tzf, vad, threads: 2);
    language = languageIn(models.languages, asked);
    session = models.session(language);
  } catch (e) {
    reply.send(["failed", "$pack: $e"]);
  }

  final turns = TinyAsrTurns();
  void say(Iterable<String> heard) {
    for (final text in heard) {
      reply.send(["heard", text]);
    }
  }

  try {
    await for (final message in port) {
      if (message case ["close"]) break;
      final live = session;
      if (live == null) continue;
      if (message case ["audio", final Float32List frame]) {
        say(
          turns.add(
            live.push(frame),
            seconds: frame.length / TinyAsrSession.sampleRate,
          ),
        );
      } else if (message case ["flush"]) {
        // A new session rather than pushing on after finish, which the API
        // does not promise to allow; the loaded models are what is costly.
        say(turns.add(live.finish()));
        say([?turns.rest()]);
        live.free();
        session = null;
        session = models!.session(language);
        reply.send(["flushed"]);
      }
    }
  } catch (e) {
    // Uncaught, the isolate would die with nobody told and the pack loaded.
    reply.send(["failed", "$pack: $e"]);
  }
  session?.free();
  models?.free();
  port.close();
  reply.send(["closed"]);
}

/// Which of the loaded pack's [languages] to hear [asked] in: the match, or
/// its first where it has none, logged.
String languageIn(List<String> languages, String? asked) {
  if (TinyAsrModel.languageFor(asked, languages) case final code?) return code;
  if (asked != null) {
    logFailure(
      "voice",
      "TinyASR pack has no $asked; hearing ${languages.first}",
    );
  }
  return languages.first;
}
