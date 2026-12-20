import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:http/http.dart" as http;

import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/tool_arg.dart";
import "live_events.dart";
import "live_message.dart";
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
  final String _transcriber;
  final http.Client _client;
  final Uri _baseUrl;
  final Map<String, String> _headers;
  final String? _voice;

  static const _alreadyReplying = "conversation_already_has_active_response";

  final _events = LiveEvents();

  /// Which reply answered which of the user's words.
  late final _heard = HeardWords(_events.add);

  /// While there is a reply the service refuses to be asked for another;
  /// [_owed] is the one to ask for after it.
  var _reply = _Reply.none;
  var _owed = false;

  var _userSpeaking = false;
  var _playing = false;
  var _brief = const LiveBrief("");

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _call.level;

  @override
  bool get watches => false;

  @override
  bool get canBeSpokenOver => true;

  @override
  Future<void> open(LiveBrief brief) async {
    _brief = brief;
    final request =
        http.MultipartRequest("POST", under(_baseUrl, "realtime/calls"))
          ..headers.addAll({..._headers, "accept": "application/sdp"})
          ..fields["sdp"] = await _call.offer("oai-events")
          ..fields["session"] = jsonEncode(_settings(brief.instructions));
    final response = await sendChecked(_client, request);
    await _call.accept(await response.stream.bytesToString());
    _call.messages.listen(
      _read,
      onError: (Object e) => _end(LiveFailure.wordsOf(e)),
      onDone: _end,
      cancelOnError: true,
    );
    // It takes no video: it is shown the screen as it starts and with what
    // came of each lent tool.
    await _showScreen();
  }

  /// Puts the screen now into the conversation, where there is sight.
  Future<void> _showScreen() async {
    final picture = await _brief.sight?.look();
    if (picture == null) return;
    _send({
      "type": "conversation.item.create",
      "item": {
        "type": "message",
        "role": "user",
        "content": [
          {"type": "input_text", "text": picture.caption},
          {
            "type": "input_image",
            "image_url": "data:image/jpeg;base64,${base64Encode(picture.jpeg)}",
          },
        ],
      },
    });
  }

  /// Runs the lent [tool] for call [id], answers the call, shows the screen
  /// as it now is, and asks for the reply that follows from it.
  Future<void> _run(String id, LiveTool tool, String? arguments) async {
    String result;
    try {
      result = await tool.run(decodeArgs(arguments) ?? const {});
    } catch (e) {
      logFailure("voice", "${tool.name} failed", e.runtimeType);
      result = "Failed: $e";
    }
    _send({"type": "conversation.item.create", "item": _outputOf(id, result)});
    await _showScreen();
    _askToSpeak();
  }

  Map<String, dynamic> _settings(String instructions) => {
    "type": "realtime",
    "model": _model,
    "instructions": instructions,
    "output_modalities": ["audio"],
    "audio": {
      "input": {
        "turn_detection": {"type": "semantic_vad"},
        "transcription": {"model": _transcriber},
      },
      "output": {"voice": ?_voice},
    },
    "tools": [
      for (final (:name, :description, :schema) in _brief.declared)
        {
          "type": "function",
          "name": name,
          "description": description,
          "parameters": schema,
        },
    ],
    "tool_choice": "auto",
  };

  @override
  void setMicrophone(bool on, {bool finish = false}) => _call.setMicrophone(on);

  @override
  void report(String result, {ToolCalled? to}) {
    _send({
      "type": "conversation.item.create",
      "item": to == null
          ? {
              "type": "message",
              "role": "system",
              "content": [
                {"type": "input_text", "text": result},
              ],
            }
          : _outputOf(to.id, result),
    });
    _askToSpeak();
  }

  Map<String, dynamic> _outputOf(String call, String result) => {
    "type": "function_call_output",
    "call_id": call,
    "output": result,
  };

  /// A user mid-sentence is answered once they finish, by a reply that has
  /// read what was reported.
  void _askToSpeak() {
    if (_userSpeaking) return;
    if (_reply != _Reply.none) {
      _owed = true;
    } else {
      _reply = _Reply.asked;
      _send({"type": "response.create"});
    }
  }

  @override
  void hush() {
    if (_reply != _Reply.none) _send({"type": "response.cancel"});
    if (_playing) _send({"type": "output_audio_buffer.clear"});
  }

  @override
  Future<void> close() {
    _heard.close();
    return _call.close();
  }

  void _send(Map<String, dynamic> event) => _call.send(jsonEncode(event));

  void _read(String message) {
    switch (liveMessage(message)) {
      case {"type": "input_audio_buffer.speech_started"}:
        _userSpeaking = true;
      // Only an utterance the service kept is put into words.
      case {
        "type": "input_audio_buffer.committed",
        "item_id": final String item,
      }:
        _userSpeaking = false;
        _heard.spoken(item);
      case {
        "type": "conversation.item.input_audio_transcription.completed",
        "item_id": final String item,
        "transcript": final String said,
      }:
        _heard.written(item, said);
      case {
        "type": "conversation.item.input_audio_transcription.failed",
        "item_id": final String item,
      }:
        logFailure("voice", "an utterance was not put into words");
        _heard.written(item, "");
      case {"type": "response.created"}:
        _userSpeaking = false;
        _reply = _Reply.making;
      case {"type": "response.done", "response": final Map response}:
        _reply = _Reply.none;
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
        if (_reply != _Reply.asked) return;
        final making = error["code"] == _alreadyReplying;
        _owed |= making;
        _reply = making ? _Reply.making : _Reply.none;
    }
  }

  /// What the reply came to. One cut short answered nothing: what the user
  /// said stays for the reply that follows.
  void _replied(Map response) {
    if (response case {
      "status": "failed",
      "status_details": {"error": final Map error},
    }) {
      return _end(Verbatim("${error["message"] ?? error["code"]}"));
    }
    if (response["status"] != "completed") return;
    final output = response["output"];
    if (output is! List) return;
    // Each tool is called once a reply: the first call is the one taken.
    final calls = <String, LiveEvent Function(String heard)>{};
    var silent = false;
    for (final item in output) {
      switch (item) {
        case {
          "type": "function_call",
          "name": SilenceTool.name,
          "call_id": final String id,
        }:
          silent = true;
          // Answered and no reply asked for, which would have it speak.
          _send({
            "type": "conversation.item.create",
            "item": _outputOf(id, SilenceTool.result),
          });
        case {
          "type": "function_call",
          "name": final String tool && (HandOffTool.name || AnswerTool.name),
          "call_id": final String id,
        }:
          final arguments = decodeArgs(item["arguments"] as String?);
          calls[tool] ??= (heard) =>
              ToolCalled.of(tool, id, arguments: arguments, heard: heard);
        case {
              "type": "function_call",
              "name": final String tool,
              "call_id": final String id,
            }
            when _brief.lent(tool) != null:
          unawaited(_run(id, _brief.lent(tool)!, item["arguments"] as String?));
      }
    }
    if (calls.isNotEmpty) return calls.values.forEach(_heard.answered);
    final said = [
      for (final item in output)
        if (item case {"type": "message", "content": final List content})
          for (final part in content)
            if (part case {"transcript": final String text}) text.trim(),
    ].where((text) => text.isNotEmpty).join(" ");
    if (said.isEmpty && !silent) return;
    _heard.answered((heard) => Answered(heard: heard, said: said));
  }

  void _end([Phrase? error]) {
    _heard.close();
    _events.end(error);
  }
}

/// The service's reply, as far as it has got: asked for and not yet started,
/// or being made.
enum _Reply { none, asked, making }
