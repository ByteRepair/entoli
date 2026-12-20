import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "gemini_live_socket.dart";

/// What a Live conversation with [model] is opened with: it answers aloud,
/// writes both sides down, and may call [tools].
Map<String, dynamic> geminiSetup(
  String model,
  String instructions,
  Iterable<({String name, String description, Map<String, dynamic> schema})>
  tools, {
  String? voice,
}) => {
  "model": "models/$model",
  "generationConfig": {
    "responseModalities": ["AUDIO"],
    if (voice != null)
      "speechConfig": {
        "voiceConfig": {
          "prebuiltVoiceConfig": {"voiceName": voice},
        },
      },
  },
  "systemInstruction": {
    "parts": [
      {"text": instructions},
    ],
  },
  "tools": [
    {
      "functionDeclarations": [
        for (final tool in tools)
          {
            "name": tool.name,
            "description": tool.description,
            // The service refuses a schema that takes nothing.
            if ((tool.schema["properties"] as Map).isNotEmpty)
              "parameters": tool.schema,
          },
      ],
    },
  ],
  // Without it the service ends a conversation that fills its context: two
  // minutes with video, fifteen with sound alone.
  "contextWindowCompression": {"slidingWindow": <String, dynamic>{}},
  "inputAudioTranscription": <String, dynamic>{},
  "outputAudioTranscription": <String, dynamic>{},
};

/// The connection of a Gemini Live conversation: one after another, the
/// sockets it is held over. The service ends each after some minutes, and the
/// next takes the conversation up where the last left it, which nothing above
/// this is told.
class GeminiLink {
  GeminiLink(
    this._endpoint, {
    required this._setup,
    required this._onMessage,
    required this._onEnded,
    required this._dial,
  });

  final Uri _endpoint;
  final LiveDial _dial;

  /// What a socket is opened with, before the handle it resumes under.
  final Map<String, dynamic> _setup;

  final void Function(Map<String, dynamic> message) _onMessage;

  /// The conversation is over, and not by [close].
  final void Function(Phrase why) _onEnded;

  /// Null while there is none to send on, when what is sent waits in
  /// [_unsent] for the next.
  GeminiLiveSocket? _socket;
  final _unsent = <void Function(GeminiLiveSocket socket)>[];

  /// What the next socket resumes under. Spent by the socket it opens, so one
  /// that will not open is not tried twice.
  String? _resumeWith;

  /// The next socket is being opened, the conversation still on the last:
  /// that one closing meanwhile ends nothing.
  var _resuming = false;
  var _closed = false;

  /// Opens a socket and sets the conversation up on it, returning once the
  /// service has taken that.
  Future<void> connect() async {
    final setup = {
      ..._setup,
      "sessionResumption": {"handle": ?_resumeWith},
    };
    _resumeWith = null;
    final socket = await GeminiLiveSocket.connect(
      _endpoint,
      setup: setup,
      dial: _dial,
    );
    // Closed while it connected: nothing else would close this one.
    if (_closed) {
      socket.close();
      throw LiveFailure.over;
    }
    final last = _socket;
    _socket = socket;
    _unsent
      ..forEach((say) => say(socket))
      ..clear();
    last?.close();
    socket.messages.listen((message) {
      if (socket == _socket) _read(message);
    }, onDone: () => _dropped(socket));
  }

  void hear(Uint8List samples) => _say((socket) => socket.hear(samples));
  void endAudio() => _say((socket) => socket.endAudio());

  /// Says [text] to the model as the user's.
  void tell(String text) => _send({
    "realtimeInput": {"text": text},
  });

  /// Shows the model [jpeg], the next frame of its video.
  void show(Uint8List jpeg) => _send({
    "realtimeInput": {
      "video": {"data": base64Encode(jpeg), "mimeType": "image/jpeg"},
    },
  });

  /// Answers call [id] of [tool].
  void answer(String id, String tool, Map<String, dynamic> response) => _send({
    "toolResponse": {
      "functionResponses": [
        {"id": id, "name": tool, "response": response},
      ],
    },
  });

  void _send(Map<String, dynamic> message) =>
      _say((socket) => socket.send(message));

  void _say(void Function(GeminiLiveSocket socket) say) {
    if (_closed) return;
    _socket == null ? _unsent.add(say) : say(_socket!);
  }

  void close() {
    _closed = true;
    _socket?.close();
  }

  void _read(Map<String, dynamic> message) {
    switch (message) {
      case {"sessionResumptionUpdate": {"newHandle": final String handle}}:
        if (handle.isNotEmpty) _resumeWith = handle;
      // This socket is about to be closed: the next is opened under it.
      case {"goAway": _}:
        if (_resumeWith != null) unawaited(_resume());
      default:
        _onMessage(message);
    }
  }

  /// A socket that closed: the conversation's own is taken up again where
  /// the service said how, and ends it otherwise.
  void _dropped(GeminiLiveSocket socket) {
    if (socket != _socket || _closed) return;
    _socket = null;
    if (_resuming) return;
    if (_resumeWith == null) {
      final why = socket.closeReason;
      return _onEnded(
        why == null ? Phrase((tr) => tr.model.theCallDropped) : Verbatim(why),
      );
    }
    unawaited(_resume());
  }

  Future<void> _resume() async {
    if (_resuming) return;
    _resuming = true;
    try {
      await connect();
    } catch (e) {
      if (!_closed) _onEnded(LiveFailure.wordsOf(e));
    } finally {
      _resuming = false;
    }
  }
}
