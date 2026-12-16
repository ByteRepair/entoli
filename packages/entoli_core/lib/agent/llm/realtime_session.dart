import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:http/http.dart" as http;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "http_stream.dart";

/// A speech-to-speech model over OpenAI's Realtime API: the call is made by
/// posting this end's offer with the session's settings to `/realtime/calls`,
/// and everything but the audio is JSON on the call's channel.
///
/// The service hears where an utterance ends, answers it, and stops answering
/// where the user speaks over it.
class RealtimeSession implements LiveSession {
  RealtimeSession(
    this._call, {
    required this._model,
    required this._transcriber,
    required this._client,
    required this._baseUrl,
    required this._headers,
    this._voice,
  });

  final LiveCall _call;
  final String _model;

  /// What turns the user's speech into the words the chat keeps.
  final String? _transcriber;
  final http.Client _client;
  final Uri _baseUrl;
  final Map<String, String> _headers;
  final String? _voice;

  static const _alreadyReplying = "conversation_already_has_active_response";

  final _events = StreamController<LiveEvent>();

  /// What the user has said that nothing has answered yet, and the utterances
  /// still being put into words. An answer waits for the second to empty, so
  /// it is never told apart from the words it answers.
  final _heard = <String>[];
  final _transcribing = <String>{};
  LiveEvent Function(String heard)? _answer;

  /// The service is making a reply, during which it refuses to be asked for
  /// another; [_owed] is the one to ask for after it.
  var _replying = false;
  var _owed = false;

  /// A reply was asked for and the service has not said it started.
  var _asked = false;

  /// An answer does not wait on words for ever: an utterance the service
  /// never puts into words would hold every answer after it.
  Timer? _waiting;
  static const _wordsWithin = Duration(seconds: 5);
  var _userSpeaking = false;
  var _playing = false;

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _call.level;

  @override
  bool get canBeSpokenOver => true;

  @override
  Future<void> open(String instructions) async {
    final request =
        http.MultipartRequest("POST", under(_baseUrl, "realtime/calls"))
          ..headers.addAll({..._headers, "accept": "application/sdp"})
          ..fields["sdp"] = await _call.offer("oai-events")
          ..fields["session"] = jsonEncode(_settings(instructions));
    final response = await sendChecked(_client, request);
    await _call.accept(await response.stream.bytesToString());
    _call.messages.listen(
      _read,
      onError: (Object e) => _end("$e"),
      onDone: _end,
      cancelOnError: true,
    );
  }

  Map<String, dynamic> _settings(String instructions) => {
    "type": "realtime",
    "model": _model,
    "instructions": instructions,
    "output_modalities": ["audio"],
    "audio": {
      "input": {
        "turn_detection": {"type": "semantic_vad"},
        if (_transcriber case final transcriber?)
          "transcription": {"model": transcriber},
      },
      "output": {"voice": ?_voice},
    },
    "tools": [
      {
        "type": "function",
        "name": HandOffTool.name,
        "description": HandOffTool.description,
        "parameters": HandOffTool.schema,
      },
    ],
    "tool_choice": "auto",
  };

  @override
  void setMicrophone(bool on, {bool finish = false}) => _call.setMicrophone(on);

  @override
  void report(String result, {String? handOff}) {
    _send({
      "type": "conversation.item.create",
      "item": handOff == null
          ? {
              "type": "message",
              "role": "system",
              "content": [
                {"type": "input_text", "text": result},
              ],
            }
          : {
              "type": "function_call_output",
              "call_id": handOff,
              "output": result,
            },
    });
    _askToSpeak();
  }

  /// A user mid-sentence is answered once they finish, by a reply that has
  /// read what was reported.
  void _askToSpeak() {
    if (_userSpeaking) return;
    if (_replying) {
      _owed = true;
    } else {
      _replying = _asked = true;
      _send({"type": "response.create"});
    }
  }

  @override
  void hush() {
    if (_replying) _send({"type": "response.cancel"});
    if (_playing) _send({"type": "output_audio_buffer.clear"});
  }

  @override
  Future<void> close() {
    _waiting?.cancel();
    return _call.close();
  }

  void _send(Map<String, dynamic> event) => _call.send(jsonEncode(event));

  void _read(String message) {
    final Object? event;
    try {
      event = jsonDecode(message);
    } on FormatException {
      return logFailure("voice", "a live event was not JSON");
    }
    switch (event) {
      case {"type": "input_audio_buffer.speech_started"}:
        _userSpeaking = true;
      // Only an utterance the service kept is put into words.
      case {
        "type": "input_audio_buffer.committed",
        "item_id": final String item,
      }:
        _userSpeaking = false;
        if (_transcriber != null) _transcribing.add(item);
      case {
        "type": "conversation.item.input_audio_transcription.completed",
        "item_id": final String item,
        "transcript": final String said,
      }:
        _transcribed(item, said);
      case {
        "type": "conversation.item.input_audio_transcription.failed",
        "item_id": final String item,
      }:
        logFailure("voice", "an utterance was not put into words");
        _transcribed(item, "");
      case {"type": "response.created"}:
        _userSpeaking = false;
        _replying = true;
        _asked = false;
      case {"type": "response.done", "response": final Map response}:
        _replying = false;
        _replied(response);
        if (_owed) {
          _owed = false;
          _askToSpeak();
        }
      case {"type": "output_audio_buffer.started"}:
        _playing = true;
        _events.add(const VoiceSpeaking(true));
      case {
        "type": "output_audio_buffer.stopped" || "output_audio_buffer.cleared",
      }:
        _playing = false;
        _events.add(const VoiceSpeaking(false));
      case {"type": "error", "error": final Map error}:
        logFailure("voice", "a live event was refused", error["code"]);
        // Refused for a reply already being made, it is asked again after
        // that one; refused otherwise, there is no reply to wait for.
        if (_asked) {
          _asked = false;
          if (error["code"] == _alreadyReplying) {
            _owed = true;
          } else {
            _replying = false;
          }
        }
    }
  }

  void _transcribed(String item, String said) {
    if (!_transcribing.remove(item)) return;
    if (said.trim().isNotEmpty) _heard.add(said.trim());
    _settle();
  }

  /// What the reply came to. One cut short answered nothing: what the user
  /// said stays for the reply that follows.
  void _replied(Map response) {
    if (response case {
      "status": "failed",
      "status_details": {"error": final Map error},
    }) {
      return _end("${error["message"] ?? error["code"]}");
    }
    if (response["status"] != "completed") return;
    final output = response["output"];
    if (output is! List) return;
    for (final item in output) {
      if (item case {
        "type": "function_call",
        "name": HandOffTool.name,
        "call_id": final String id,
      }) {
        _answer = (heard) => HandedOff(id, heard: heard);
        return _settle();
      }
    }
    final said = [
      for (final item in output)
        if (item case {"type": "message", "content": final List content})
          for (final part in content)
            if (part case {"transcript": final String text}) text.trim(),
    ].where((text) => text.isNotEmpty).join(" ");
    if (said.isEmpty) return;
    _answer = (heard) => Answered(heard: heard, said: said);
    _settle();
  }

  /// Reports the answer once every utterance before it is in words.
  void _settle() {
    final answer = _answer;
    if (answer == null) return;
    if (_transcribing.isNotEmpty) {
      _waiting ??= Timer(_wordsWithin, () {
        logFailure("voice", "an utterance was never put into words");
        _transcribing.clear();
        _settle();
      });
      return;
    }
    _waiting?.cancel();
    _waiting = null;
    _answer = null;
    final heard = _heard.join(" ");
    _heard.clear();
    _events.add(answer(heard));
  }

  void _end([String? error]) {
    _waiting?.cancel();
    if (_events.isClosed) return;
    _events.add(LiveEnded(error));
    unawaited(_events.close());
  }
}
