import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/agent/llm/gemini_link.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure, DesktopPicture, DesktopVision;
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
    required this._link,
    required this._executor,
    required this._vision,
  });

  final LiveVideoLink _link;
  final CephalonExecutor _executor;
  final DesktopVision _vision;
  static const _maxWidth = 1024;

  static const handedOff =
      "Started. You will be told what came of it, so carry on meanwhile.";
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

  /// What the user has said this turn, which a hand-off carries.
  final _heard = StringBuffer();

  /// The part of [_heard] not yet reported.
  final _unreported = StringBuffer();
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
    // The microphone may have been toggled while the device opened; settle it
    // once the recorder exists.
    audio.setMicrophone(false);
    audio.setMicrophone(_microphone);
    final gemini = _gemini = GeminiLink(
      _link.endpoint,
      setup: geminiSetup(
        _link.model,
        cephalonPrompt(CommandChannel.tool, instructions),
        const [
          (
            name: DesktopTool.name,
            description: DesktopTool.description,
            schema: DesktopTool.schema,
          ),
          (
            name: HandOffTool.name,
            description: HandOffTool.description,
            schema: HandOffTool.schema,
          ),
        ],
      ),
      onMessage: _read,
      onEnded: _events.end,
      dial: _link.devices.dial,
    );
    await gemini.connect();
    _hearing = audio.heard.listen(
      gemini.hear,
      onError: (Object e) => _events.end(LiveFailure.wordsOf(e)),
    );
    _watching = _vision
        .frames(fps: 1, maxWidth: _maxWidth)
        .listen(
          _see,
          onError: _blinded,
          onDone: () => _blinded(const DesktopFailure("capture")),
        );
  }

  /// The feed ended, as when the user stops sharing the screen. Nothing more
  /// is done to a desktop the model cannot see.
  void _blinded(Object why) {
    if (_closed || _events.ended) return;
    logFailure("cephalon", "the desktop can no longer be seen", why);
    _latest = null;
    unawaited(stop());
    _events.end(LiveFailure.wordsOf(why));
  }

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
    _events.end();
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
              _reportHeard();
              final commands = "${(call["args"] as Map?)?["commands"] ?? ""}";
              final generation = _generation;
              _driving = _driving.then((_) => _drive(id, commands, generation));
            case {"id": final String id, "name": HandOffTool.name}:
              final heard = "$_heard".trim();
              final words = heard.isEmpty ? _lastTold : heard;
              _heard.clear();
              _unreported.clear();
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
      _unreported.write(text);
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
    _reportHeard();
    final said = "$_said".trim();
    _said.clear();
    _heard.clear();
    if (said.isNotEmpty) _events.add(CephalonSaid(said));
    // Behind the commands still running, whose results belong to this turn.
    _driving = _driving.then((_) => _events.add(const CephalonIdle()));
  }

  void _reportHeard() {
    final heard = "$_unreported".trim();
    _unreported.clear();
    if (heard.isNotEmpty) _events.add(CephalonHeard(heard));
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
    final batch = _executor.batch(picture);
    final reports = <String>[];
    for (final command in commands) {
      if (generation != _generation || _closed) {
        return _respond(id, DesktopTool.name, [...reports, stopped].join("\n"));
      }
      final result = await batch.run(command);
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

  void _respond(String id, String tool, String result) =>
      _gemini?.send(geminiToolResponse(id, tool, {"result": result}));
}
