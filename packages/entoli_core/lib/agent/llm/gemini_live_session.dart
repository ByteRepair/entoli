import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/live_voice.dart";
import "../../model/log.dart";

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
    this._voice,
    this._dial = WebSocketChannel.connect,
  });

  static const path =
      "/ws/google.ai.generativelanguage.v1beta.GenerativeService"
      ".BidiGenerateContent";

  final LiveAudio _audio;
  final String _model;
  final Uri _endpoint;
  final String? _voice;
  final WebSocketChannel Function(Uri) _dial;

  static const _connectWithin = Duration(seconds: 15);

  final _events = StreamController<LiveEvent>();
  WebSocketChannel? _socket;
  StreamSubscription<Uint8List>? _hearing;
  StreamSubscription<bool>? _playing;
  late String _instructions;

  /// What takes the conversation up on a new socket: the service ends each
  /// one after some minutes. Spent by the socket it opens, so one that will
  /// not open is not tried twice.
  String? _resumeWith;

  /// The next socket being opened, the conversation still on the last: that
  /// one closing meanwhile ends nothing.
  Future<void>? _resuming;

  /// A hand-off held for the user's words, which the service writes down in
  /// pieces, some or all of them after the call they led to.
  String? _handingOff;
  Timer? _wordsDue;
  static const _wordsWithin = Duration(seconds: 5);
  static const _wordsSettle = Duration(milliseconds: 500);

  /// Both sides of the turn being held, as the service writes them down.
  final _heard = StringBuffer();
  final _said = StringBuffer();

  /// The service is answering, and whether that answer was stopped here: the
  /// rest of it still arrives, and is neither played nor kept.
  var _answering = false;
  var _stopped = false;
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
    _instructions = instructions;
    await _audio.open();
    if (_closed) throw _over;
    await _connect();
    _hearing = _audio.heard.listen(
      (samples) => _send({
        "realtimeInput": {
          "audio": {
            "data": base64Encode(samples),
            "mimeType": "audio/pcm;rate=${LiveAudio.heardRate}",
          },
        },
      }),
    );
    _playing = _audio.speaking.listen(
      (speaking) => _events.add(VoiceSpeaking(speaking)),
    );
  }

  /// Opens a socket and sets the conversation up on it, returning once the
  /// service has taken that.
  Future<void> _connect() async {
    final socket = _dial(_endpoint);
    final taken = Completer<void>();
    try {
      await socket.ready.timeout(_connectWithin);
    } catch (e) {
      logFailure("voice", "the live socket did not open", e.runtimeType);
      throw _refused;
    }
    socket.stream.listen(
      (frame) {
        final message = _decoded(frame);
        if (message == null) return;
        if (!taken.isCompleted && message.containsKey("setupComplete")) {
          return taken.complete();
        }
        if (socket == _socket) _read(message);
      },
      onError: (Object e) => _dropped(socket, taken),
      onDone: () => _dropped(socket, taken),
      cancelOnError: true,
    );
    final resumeWith = _resumeWith;
    _resumeWith = null;
    socket.sink.add(jsonEncode({"setup": _setup(resumeWith)}));
    await taken.future.timeout(
      _connectWithin,
      onTimeout: () {
        unawaited(socket.sink.close());
        throw _refused;
      },
    );
    // Closed while it connected: nothing else would close this one.
    if (_closed) {
      unawaited(socket.sink.close());
      throw _over;
    }
    final last = _socket;
    _socket = socket;
    unawaited(last?.sink.close());
  }

  static StateError get _over => StateError("The call is over.");
  static StateError get _refused => StateError("The call did not connect.");

  Map<String, dynamic> _setup(String? resumeWith) => {
    "model": "models/$_model",
    "generationConfig": {
      "responseModalities": ["AUDIO"],
      if (_voice case final voice?)
        "speechConfig": {
          "voiceConfig": {
            "prebuiltVoiceConfig": {"voiceName": voice},
          },
        },
    },
    "systemInstruction": {
      "parts": [
        {"text": _instructions},
      ],
    },
    "tools": [
      {
        "functionDeclarations": [
          {"name": HandOffTool.name, "description": HandOffTool.description},
        ],
      },
    ],
    "inputAudioTranscription": <String, dynamic>{},
    "outputAudioTranscription": <String, dynamic>{},
    "sessionResumption": {"handle": ?resumeWith},
  };

  /// The service sends its JSON as text or as bytes.
  Map<String, dynamic>? _decoded(Object? frame) {
    try {
      final json = jsonDecode(
        frame is List<int> ? utf8.decode(frame) : "$frame",
      );
      if (json is Map<String, dynamic>) return json;
    } on FormatException {
      // Falls through to the line below.
    }
    logFailure("voice", "a live message was not JSON");
    return null;
  }

  /// A socket that closed: the conversation's own is taken up again where
  /// the service said how, and ends it otherwise.
  void _dropped(WebSocketChannel socket, Completer<void> taken) {
    final reason = socket.closeReason;
    if (!taken.isCompleted) {
      return taken.completeError(
        StateError(
          reason == null || reason.isEmpty
              ? "The call did not connect."
              : reason,
        ),
      );
    }
    if (socket != _socket || _closed || _resuming != null) return;
    if (_resumeWith == null) return _end(reason ?? "The call dropped.");
    _resume();
  }

  void _resume() {
    _resuming ??= _connect()
        .then(
          (_) {},
          onError: (Object e) => _end(e is StateError ? e.message : "$e"),
        )
        .whenComplete(() => _resuming = null);
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) {
    if (on == _microphone) return;
    _microphone = on;
    _audio.setMicrophone(on);
    // Told the audio stopped, the service answers what it has heard without
    // waiting for a silence that is not coming.
    if (!on) {
      _send({
        "realtimeInput": {"audioStreamEnd": true},
      });
    }
  }

  @override
  void report(String result, {String? handOff}) => _send(
    handOff == null
        ? {
            "realtimeInput": {"text": result},
          }
        : {
            "toolResponse": {
              "functionResponses": [
                {
                  "id": handOff,
                  "name": HandOffTool.name,
                  "response": {"result": result},
                },
              ],
            },
          },
  );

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
    // Not waited on: the service may never answer the goodbye.
    unawaited(_socket?.sink.close());
    await _audio.close();
    _end();
  }

  void _send(Map<String, dynamic> message) {
    if (_closed) return;
    _socket?.sink.add(jsonEncode(message));
  }

  void _read(Map<String, dynamic> message) {
    switch (message) {
      case {"serverContent": final Map content}:
        _answered(content);
      case {"toolCall": {"functionCalls": final List calls}}:
        for (final call in calls) {
          if (call case {"id": final String id, "name": HandOffTool.name}) {
            _handOff();
            _handingOff = id;
            _awaitWords();
          }
        }
      case {"sessionResumptionUpdate": {"newHandle": final String handle}}:
        if (handle.isNotEmpty) _resumeWith = handle;
      // This socket is about to be closed: the next is opened under it.
      case {"goAway": _}:
        if (_resumeWith != null) _resume();
    }
  }

  /// Holds the hand-off until its words have stopped coming, or were never
  /// going to.
  void _awaitWords() {
    _wordsDue?.cancel();
    _wordsDue = Timer(_heard.isEmpty ? _wordsWithin : _wordsSettle, _handOff);
  }

  /// Hands off what is held, with the words there are.
  void _handOff() {
    _wordsDue?.cancel();
    _wordsDue = null;
    final id = _handingOff;
    _handingOff = null;
    if (id != null && !_events.isClosed) {
      _events.add(HandedOff(id, heard: _taken(_heard)));
    }
  }

  /// A piece of the service's turn: what it heard, what it says and the
  /// sound of that, and how the turn ended.
  void _answered(Map content) {
    if (content case {"inputTranscription": {"text": final String text}}) {
      _heard.write(text);
      if (_handingOff != null) _awaitWords();
    }
    if (content case {"outputTranscription": {"text": final String text}}) {
      _answering = true;
      _said.write(text);
    }
    if (content case {"modelTurn": {"parts": final List parts}}) {
      _answering = true;
      for (final part in parts) {
        if (part case {"inlineData": {"data": final String samples}}) {
          if (!_stopped) _audio.play(base64Decode(samples));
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
    _answering = _stopped = false;
    // One cut short answered nothing: what the user said stays for the
    // answer that follows.
    if (stopped || said.isEmpty) return;
    // What was heard is the agent's, held until the last of it is here.
    if (_handingOff != null) return;
    _events.add(Answered(heard: _taken(_heard), said: said));
  }

  String _taken(StringBuffer words) {
    final said = "$words".trim();
    words.clear();
    return said;
  }

  void _end([String? error]) {
    _wordsDue?.cancel();
    if (_events.isClosed) return;
    _events.add(LiveEnded(error));
    unawaited(_events.close());
  }
}
