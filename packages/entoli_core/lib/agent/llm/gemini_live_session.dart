import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:flutter/foundation.dart" show ValueListenable;

import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";
import "gemini_link.dart";
import "live_events.dart";

/// A speech-to-speech model over Gemini's Live API: one socket of JSON, the
/// audio inside it as samples both ways.
///
/// The service hears where an utterance ends, answers it, writes down both
/// sides, and stops answering where the user speaks over it.
class GeminiLiveSession implements LiveSession {
  GeminiLiveSession(
    this._audio, {
    required this._model,
    required this._endpoint,
    required this._dial,
    this._voice,
    this._tools = liveTools,
    this._run,
    this._speaks = true,
  });

  final LiveAudio _audio;
  final String _model;
  final Uri _endpoint;
  final String? _voice;
  final LiveDial _dial;
  final List<LiveTool> _tools;

  /// Runs a call of a tool that is none of [liveTools], and answers what came
  /// of it.
  final Future<String> Function(String tool, Map<dynamic, dynamic> arguments)?
  _run;

  /// Whether what it says is played, rather than only written down.
  final bool _speaks;

  final _events = LiveEvents();
  GeminiLink? _link;
  StreamSubscription<Uint8List>? _hearing;
  StreamSubscription<bool>? _playing;

  /// Calls held for the user's words, which the service writes down in
  /// pieces, some or all of them after the call they led to.
  final _calls = <ToolCalled Function(String heard)>[];
  Timer? _wordsDue;

  /// The words of the turn being held went with an earlier call of it, so a
  /// call that follows has none to wait for.
  var _wordsTaken = false;
  static const _wordsWithin = Duration(seconds: 5);
  static const _wordsSettle = Duration(milliseconds: 500);

  /// Both sides of the turn being held, as the service writes them down.
  final _heard = StringBuffer();
  final _said = StringBuffer();

  /// The service is answering, and whether that answer was stopped here: the
  /// rest of it still arrives, and is neither played nor kept.
  var _answering = false;
  var _stopped = false;

  /// It chose to say nothing in the turn being held.
  var _silent = false;
  var _microphone = false;
  var _closed = false;

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _audio.level;

  @override
  bool get canBeSpokenOver => _audio.cancelsEcho;

  @override
  Future<void> open(String instructions) async {
    await _audio.open(speaker: _speaks);
    if (_closed) throw LiveFailure.over;
    final link = _link = GeminiLink(
      _endpoint,
      setup: geminiSetup(_model, instructions, _tools, voice: _voice),
      onMessage: _read,
      onEnded: _end,
      dial: _dial,
    );
    await link.connect();
    _hearing = _audio.heard.listen(
      link.hear,
      onError: (Object e) => _end(LiveFailure.wordsOf(e)),
    );
    _playing = _audio.speaking.listen(
      (speaking) => _events.add(VoiceSpeaking(speaking)),
    );
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) {
    if (on == _microphone) return;
    _microphone = on;
    _audio.setMicrophone(on);
    if (!on) _link?.endAudio();
  }

  /// The words heard that have no answer yet.
  String get hearing => "$_heard".trim();

  /// [hearing], which no answer or call reported from here on carries. Empty
  /// where a call held is still to report it.
  String takeHearing() => _calls.isEmpty ? _taken(_heard) : "";

  /// Says [text] as the user's, who typed it: no words are to be heard.
  void type(String text) {
    _wordsTaken = true;
    _link?.tell(text);
  }

  /// Shows the model [jpeg], the next frame of what it watches.
  void show(Uint8List jpeg) => _link?.show(jpeg);

  @override
  void report(String result, {ToolCalled? to}) => to == null
      ? _link?.tell(result)
      : _link?.answer(to.id, to.tool, {"result": result});

  @override
  void hush() {
    _audio.hush();
    if (_answering) _stopped = true;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _wordsDue?.cancel();
    await _hearing?.cancel();
    await _playing?.cancel();
    _link?.close();
    await _audio.close();
    _end();
  }

  void _read(Map<String, dynamic> message) {
    switch (message) {
      case {"serverContent": final Map content}:
        _readContent(content);
      case {"toolCall": {"functionCalls": final List calls}}:
        for (final call in calls) {
          switch (call) {
            case {"id": final String id, "name": SilenceTool.name}:
              _silent = true;
              // A response has the model go on, aloud, unless it is marked
              // not to; a model that knows no marks reads it as part of the
              // result.
              _link?.answer(id, SilenceTool.name, {
                "result": SilenceTool.result,
                "scheduling": "SILENT",
              });
            case {
              "id": final String id,
              "name":
                  final String tool && (HandOffTool.name || AnswerTool.name),
            }:
              final arguments = call["args"] as Map?;
              _calls.add(
                (heard) =>
                    ToolCalled.of(tool, id, arguments: arguments, heard: heard),
              );
              _awaitWords();
            case {"id": final String id, "name": final String tool}
                when _run != null:
              unawaited(_runs(id, tool, call["args"] as Map? ?? const {}));
          }
        }
    }
  }

  Future<void> _runs(String id, String tool, Map arguments) async {
    // Acting is an answer, with nothing said beside it.
    _silent = true;
    final result = await _run!(tool, arguments);
    _link?.answer(id, tool, {"result": result});
  }

  /// Holds the calls until their words have stopped coming, or were never
  /// going to.
  void _awaitWords() {
    _wordsDue?.cancel();
    final coming = _heard.isEmpty && !_wordsTaken;
    _wordsDue = Timer(coming ? _wordsWithin : _wordsSettle, _reportCalls);
  }

  /// Reports the calls held, the first with the words there are.
  void _reportCalls() {
    if (_heard.isEmpty && !_wordsTaken) {
      logFailure("voice", "an utterance's words never came");
    }
    _wordsTaken = true;
    for (final call in _calls) {
      _events.add(call(_taken(_heard)));
    }
    _calls.clear();
  }

  /// A piece of the service's turn: what it heard, what it says and the
  /// sound of that, and how the turn ended.
  void _readContent(Map content) {
    if (content case {"inputTranscription": {"text": final String text}}) {
      _heard.write(text);
      if (_calls.isNotEmpty) _awaitWords();
    }
    if (content case {"outputTranscription": {"text": final String text}}) {
      _answering = true;
      _said.write(text);
    }
    if (content case {"modelTurn": {"parts": final List parts}}) {
      _answering = true;
      for (final part in parts) {
        if (part case {"inlineData": {"data": final String samples}}) {
          if (_speaks && !_stopped) _audio.play(base64Decode(samples));
        }
      }
    }
    // Spoken over: what it had not got to saying is not said.
    if (content["interrupted"] == true) {
      _audio.hush();
      _stopped = true;
    }
    if (content["turnComplete"] != true) return;
    final said = _taken(_said);
    final stopped = _stopped;
    final silent = _silent;
    _answering = _stopped = _silent = _wordsTaken = false;
    // One cut short answered nothing: what the user said stays for the
    // answer that follows.
    if (stopped || said.isEmpty && !silent) return;
    // What was heard goes with the calls, held until the last of it is here.
    if (_calls.isNotEmpty) return;
    _events.add(Answered(heard: _taken(_heard), said: said));
  }

  String _taken(StringBuffer words) {
    final said = "$words".trim();
    words.clear();
    return said;
  }

  void _end([Phrase? error]) {
    _wordsDue?.cancel();
    _events.end(error);
  }
}
