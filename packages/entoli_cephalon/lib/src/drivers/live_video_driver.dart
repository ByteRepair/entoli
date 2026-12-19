import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/agent/llm/gemini_link.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;

import "../command/command.dart";
import "../command/parser.dart";
import "../executor.dart";
import "../prompt.dart";
import "../status.dart";
import "events.dart";

/// Drives the desktop with a model watching it over Gemini's Live API: the
/// desktop goes up as video and the user's voice as audio, and the model acts
/// by calling [DesktopTool].
///
/// Video is JPEG frames, at most one a second, and a reply is audio with its
/// transcript: https://ai.google.dev/gemini-api/docs/live-api
class LiveVideoDriver implements CephalonDriver {
  LiveVideoDriver({
    required this.host,
    required this._link,
    required this._executor,
  });

  final DesktopHost host;
  final LiveVideoLink _link;
  final CephalonExecutor _executor;
  static const _maxWidth = 1024;

  static const handedOff =
      "Started. You will be told what came of it, so carry on meanwhile.";
  static const nothingToHandOff =
      "Nothing was handed off: the user said nothing new since the last one.";
  static const noPicture = "Nothing was done: no picture of the screen yet.";
  static const stopped = "Nothing was done: the user stopped it.";

  final _events = CephalonEvents();
  final _parser = CommandParser();
  LiveAudio? _audio;
  GeminiLink? _gemini;
  StreamSubscription<Uint8List>? _hearing;
  StreamSubscription<DesktopPicture>? _watching;

  /// The newest frame sent, which a call of [DesktopTool] was decided on.
  DesktopPicture? _latest;

  /// Calls of [DesktopTool] run one after another.
  var _driving = Future<void>.value();

  /// Bumped by [stop]: a call queued under an older one is not run.
  var _generation = 0;

  final _heard = StringBuffer();
  final _said = StringBuffer();
  String _lastTold = "";
  var _microphone = false;
  var _closed = false;

  @override
  bool get hears => true;

  @override
  Stream<CephalonEvent> get events => _events.stream;

  @override
  Future<void> open(String instructions) async {
    final audio = _audio = _link.devices.audio();
    // Not played: what the model says is shown, as its transcript.
    await audio.open(speaker: false);
    if (_closed) throw LiveFailure.over;
    final gemini = _gemini = GeminiLink(
      _link.endpoint,
      setup: _setup(cephalonPrompt(CommandChannel.tool, instructions)),
      onMessage: _read,
      onEnded: _end,
      dial: _link.devices.dial,
    );
    await gemini.connect();
    _hearing = audio.heard.listen(
      gemini.hear,
      onError: (Object e) => _end(LiveFailure.wordsOf(e)),
    );
    _watching = host
        .frames(fps: 1, maxWidth: _maxWidth)
        .listen(
          _see,
          onError: (Object e) =>
              logFailure("cephalon", "a frame was not captured", e),
        );
  }

  Map<String, dynamic> _setup(String instructions) => {
    "model": "models/${_link.model}",
    "generationConfig": {
      "responseModalities": ["AUDIO"],
    },
    "systemInstruction": {
      "parts": [
        {"text": instructions},
      ],
    },
    "tools": [
      {
        "functionDeclarations": [
          {
            "name": DesktopTool.name,
            "description": DesktopTool.description,
            "parameters": DesktopTool.schema,
          },
          // The service refuses a schema that takes nothing.
          {"name": HandOffTool.name, "description": HandOffTool.description},
        ],
      },
    ],
    "inputAudioTranscription": <String, dynamic>{},
    "outputAudioTranscription": <String, dynamic>{},
  };

  @override
  void tell(String text) {
    if (_closed) return;
    _lastTold = text;
    report(text);
  }

  @override
  void report(String text) {
    if (_closed) return;
    _gemini?.send({
      "realtimeInput": {"text": text},
    });
  }

  @override
  void setMicrophone(bool on) {
    if (on == _microphone) return;
    _microphone = on;
    _audio?.setMicrophone(on);
    if (!on) _gemini?.endAudio();
  }

  @override
  Future<void> stop() {
    _generation++;
    return _executor.stopAll();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _hearing?.cancel();
    await _watching?.cancel();
    _gemini?.close();
    await stop();
    await _audio?.close();
    _end();
  }

  void _see(DesktopPicture picture) {
    _latest = picture;
    _gemini?.send({
      "realtimeInput": {
        "video": {"data": base64Encode(picture.jpeg), "mimeType": "image/jpeg"},
      },
    });
  }

  void _read(Map<String, dynamic> message) {
    switch (message) {
      case {"serverContent": final Map content}:
        _readContent(content);
      case {"toolCall": {"functionCalls": final List calls}}:
        for (final call in calls) {
          switch (call) {
            case {"id": final String id, "name": DesktopTool.name}:
              final commands = "${(call["args"] as Map?)?["commands"] ?? ""}";
              final generation = _generation;
              _driving = _driving.then((_) => _drive(id, commands, generation));
            case {"id": final String id, "name": HandOffTool.name}:
              final heard = "$_heard".trim();
              final words = heard.isEmpty ? _lastTold : heard;
              _heard.clear();
              _lastTold = "";
              if (words.isEmpty) {
                _respond(id, HandOffTool.name, nothingToHandOff);
              } else {
                _respond(id, HandOffTool.name, handedOff);
                _events.add(CephalonHandedOff(words));
              }
          }
        }
    }
  }

  void _readContent(Map content) {
    if (content case {"inputTranscription": {"text": final String text}}) {
      _heard.write(text);
    }
    if (content case {"outputTranscription": {"text": final String text}}) {
      _said.write(text);
    }
    if (content case {"modelTurn": {"parts": final List parts}}) {
      for (final part in parts) {
        if (part case {"text": final String text}) _said.write(text);
      }
    }
    if (content["turnComplete"] != true) return;
    final said = "$_said".trim();
    _said.clear();
    _heard.clear();
    if (said.isNotEmpty) _events.add(CephalonSaid(said));
  }

  /// Runs [lines], decided on the newest frame, and answers call [id] with
  /// what came of them. A call queued before a stop is not run.
  Future<void> _drive(String id, String lines, int generation) async {
    if (generation != _generation) {
      return _respond(id, DesktopTool.name, stopped);
    }
    final picture = _latest;
    if (picture == null || _closed) {
      return _respond(id, DesktopTool.name, noPicture);
    }
    final commands = [..._parser.feed("$lines\n"), ..._parser.close()];
    _executor.begin(picture);
    final reports = <String>[];
    for (final command in commands) {
      final result = await _executor.run(command, picture);
      _events.report(result);
      reports.add(result.report);
      if (command is FinishCommand && result.outcome == Outcome.done) break;
    }
    _respond(
      id,
      DesktopTool.name,
      [
        if (reports.isEmpty) "No commands were given.",
        ...reports,
        "Status:\n${_executor.statusBlock(_latest ?? picture)}",
      ].join("\n"),
    );
  }

  void _respond(String id, String tool, String result) => _gemini?.send({
    "toolResponse": {
      "functionResponses": [
        {
          "id": id,
          "name": tool,
          "response": {"result": result},
        },
      ],
    },
  });

  void _end([Phrase? error]) => _events.end(error);
}
