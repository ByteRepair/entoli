import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:http/http.dart" as http;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "http_stream.dart";
import "live_tools.dart";

/// OpenAI's Realtime API over WebRTC: the call is made by posting this side's
/// SDP with the session's settings to `/realtime/calls`, and everything but
/// the audio is JSON on the call's channel.
///
/// The server hears the end of an utterance, answers it, and stops answering
/// where the user speaks over it. It plays the audio out, so it knows how much
/// of a cut reply was heard and forgets the rest by itself.
class RealtimeSession implements LiveSession {
  RealtimeSession(
    this._call, {
    required this._model,
    required this._client,
    required this._baseUrl,
    required this._headers,
    this._voice,
  });

  final LiveCall _call;
  final String _model;
  final http.Client _client;
  final Uri _baseUrl;
  final Map<String, String> _headers;
  final String? _voice;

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

  @override
  Future<void> close() => _call.close();

  static const _transcriber = "gpt-4o-mini-transcribe";

  Map<String, dynamic> _settings(String instructions) => {
    "type": "realtime",
    "model": _model,
    "instructions": instructions,
    "output_modalities": ["audio"],
    "audio": {
      "input": {
        "turn_detection": {
          "type": "semantic_vad",
          "create_response": true,
          "interrupt_response": true,
        },
        "transcription": {"model": _transcriber},
      },
      "output": {"voice": ?_voice},
    },
    "tools": [
      for (final tool in liveTools)
        {
          "type": "function",
          "name": tool.name,
          "description": tool.description,
          "parameters": tool.schema,
        },
    ],
    "tool_choice": "auto",
  };

  final _events = StreamController<LiveEvent>();

  /// What each caption still being spoken holds so far.
  final _captions = <String, String>{};

  /// From the user's first sound until the server starts answering them.
  var _userSpeaking = false;

  /// The server is making a reply, which it refuses a second one during.
  var _replying = false;

  /// A reply is being played out, which outlasts the making of it.
  var _playing = false;

  /// A reply is to be asked for once the server can take the ask.
  var _owed = false;

  /// The newest ask, and whether the server has yet to answer it.
  var _ask = 0;
  var _asking = false;

  /// An empty hand-off has been sent back since the user last spoke. A model
  /// that repeats one is not asked a third time.
  var _corrected = false;

  String get _askId => "ask-$_ask";

  @override
  Stream<LiveEvent> get events => _events.stream;

  /// The call takes out of what it hears what it plays.
  @override
  bool get canBeSpokenOver => true;

  @override
  ValueListenable<double> get microphoneLevel => _call.microphoneLevel;

  @override
  ValueListenable<double> get speakerLevel => _call.speakerLevel;

  /// The service hears the silence, and takes the utterance for finished.
  @override
  void setMicrophone(bool on, {bool finish = false}) => _call.setMicrophone(on);

  @override
  void tell(String context) => _create({
    "type": "message",
    "role": "system",
    "content": [
      {"type": "input_text", "text": context},
    ],
  });

  @override
  void completeHandOff(String id, String result) => _create({
    "type": "function_call_output",
    "call_id": id,
    "output": result,
  });

  @override
  void askReply() {
    _owed = true;
    _askIfFree();
  }

  @override
  void withdrawAsk() => _owed = false;

  @override
  void cutReply() {
    _shutSpeaker();
    if (_replying) _send({"type": "response.cancel"});
    if (_playing) _send({"type": "output_audio_buffer.clear"});
  }

  /// What was already sent of the reply is not to be heard. The speaker comes
  /// back as the reply ends rather than as the next starts, whose first sound
  /// would race it.
  void _shutSpeaker() {
    if (_playing) _call.setSpeaker(false);
  }

  /// A reply under way was started before what the ask is about, so it never
  /// stands in for one.
  void _askIfFree() {
    if (!_owed || _userSpeaking || _replying || _asking) return;
    _owed = false;
    _asking = true;
    _ask++;
    _send({"type": "response.create", "event_id": _askId});
  }

  void _create(Map<String, dynamic> item) =>
      _send({"type": "conversation.item.create", "item": item});

  void _send(Map<String, dynamic> event) => _call.send(jsonEncode(event));

  void _read(String message) {
    final Object? event;
    try {
      event = jsonDecode(message);
    } on FormatException {
      return logFailure("voice", "a live event was not JSON");
    }
    switch (event) {
      case {
        "type": "input_audio_buffer.speech_started",
        "item_id": final String item,
      }:
        _userSpeaking = true;
        _corrected = false;
        _shutSpeaker();
        _events.add(UserSpoke(item));
      case {
        "type": "conversation.item.input_audio_transcription.delta",
        "item_id": final String item,
        "delta": final String delta,
      }:
        _grow(item, LiveSpeaker.user, delta);
      case {
        "type": "conversation.item.input_audio_transcription.completed",
        "item_id": final String item,
        "transcript": final String said,
      }:
        _finish(item, LiveSpeaker.user, said);
      case {
        "type": "conversation.item.input_audio_transcription.failed",
        "item_id": final String item,
      }:
        logFailure("voice", "an utterance was not transcribed");
        _finish(item, LiveSpeaker.user, "");
      case {
        "type": "response.output_audio_transcript.delta",
        "item_id": final String item,
        "delta": final String delta,
      }:
        _grow(item, LiveSpeaker.assistant, delta);
      case {
        "type": "response.output_audio_transcript.done",
        "item_id": final String item,
        "transcript": final String said,
      }:
        _finish(item, LiveSpeaker.assistant, said);
      case {"type": "response.created"}:
        _userSpeaking = false;
        _replying = true;
        _asking = false;
      // One cut short asks for half of something.
      case {
        "type": "response.output_item.done",
        "item": {
          "type": "function_call",
          "status": "completed",
          "call_id": final String id,
          "name": final String tool,
          "arguments": final String arguments,
        },
      }:
        _called(id, tool, arguments);
      case {"type": "response.done", "response": final Map response}:
        _replying = false;
        if (response case {
          "status": "failed",
          "status_details": {"error": final Map error},
        }) {
          logFailure("voice", "a live reply failed", error["code"]);
          _events.add(ReplyFailed("${error["message"] ?? error["code"]}"));
        }
        _askIfFree();
      case {"type": "output_audio_buffer.started"}:
        _playing = true;
        _events.add(const ReplyStarted());
      case {
        "type": "output_audio_buffer.stopped" || "output_audio_buffer.cleared",
      }:
        _playing = false;
        _call.setSpeaker(true);
        _events.add(const ReplyEnded());
      case {"type": "error", "error": final Map error}:
        _refused(error);
    }
  }

  void _grow(String item, LiveSpeaker speaker, String delta) {
    final said = _captions[item] = "${_captions[item] ?? ""}$delta";
    _events.add(CaptionHeard(item, speaker, said));
  }

  void _finish(String item, LiveSpeaker speaker, String said) {
    _captions.remove(item);
    _events.add(CaptionHeard(item, speaker, said.trim(), finished: true));
  }

  void _called(String id, String tool, String arguments) {
    switch (tool) {
      case handOffName:
        final request = handOffRequestIn(arguments);
        if (request != null) return _events.add(HandOffAsked(id, request));
        completeHandOff(id, "Nothing was passed on: the request was empty.");
        if (!_corrected) askReply();
        _corrected = true;
      case staySilentName:
        completeHandOff(id, "");
      default:
        logFailure("voice", "a live model called an unknown tool");
    }
  }

  /// Most errors are one event refused, the session going on. An ask refused
  /// because the server had just started a reply of its own is made again
  /// after it.
  void _refused(Map error) {
    if (error["event_id"] == _askId) {
      _asking = false;
      if (_replying) {
        _owed = true;
        return;
      }
    }
    logFailure("voice", "a live event was refused", error["code"]);
  }

  void _end([String? error]) {
    if (_events.isClosed) return;
    _events.add(LiveEnded(error));
    unawaited(_events.close());
  }
}
