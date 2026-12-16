import "dart:convert";
import "dart:typed_data";

import "package:http/http.dart" as http;
import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/live_voice.dart";
import "../../model/voice.dart";
import "http_stream.dart";
import "live_socket.dart";
import "socket_transcription.dart";
import "vocabulary.dart";

/// Mistral's realtime transcription. Everything said until the microphone
/// shuts is one utterance, heard as it goes, and a socket takes one.
class MistralTranscription extends SocketTranscription<MistralSocket> {
  MistralTranscription(
    super._audio, {
    required this._model,
    required this._client,
    required this._baseUrl,
    required this._headers,
    this._context,
    this._dial = _connect,
  });

  final String _model;
  final http.Client _client;
  final Uri _baseUrl;
  final Map<String, String> _headers;
  final String? _context;
  final WebSocketChannel Function(Uri endpoint, List<String> protocols) _dial;

  static WebSocketChannel _connect(Uri endpoint, List<String> protocols) =>
      WebSocketChannel.connect(endpoint, protocols: protocols);

  /// By a token made for it, which a socket can carry without a header: the
  /// core's cannot send one.
  @override
  Future<MistralSocket> connect() async {
    final made = await postStream(
      _client,
      under(_baseUrl, "client/sessions"),
      headers: {"content-type": "application/json", ..._headers},
      body: {"purpose": "realtime", "model": _model},
    );
    final session = jsonDecode(await made.stream.bytesToString());
    final endpoint = under(_baseUrl, "audio/transcriptions/realtime").replace(
      scheme: LiveSocket.schemeAt(_baseUrl),
      queryParameters: {"model": _model},
    );
    return MistralSocket.connect(
      _dial(endpoint, ["realtime", session["client_secret"]["value"]]),
      context: _context,
    );
  }

  @override
  void read(MistralSocket socket, Map<String, dynamic> message) {
    switch (message) {
      case {"type": "transcription.text.delta", "text": final String more}:
        report(VoiceHearing(socket.add(more).trim()));
      case {"type": "transcription.done"}:
        report(VoiceEvent.settled(socket.said));
        heardOut(socket);
      case {"type": "error", "error": {"message": final Object why}}:
        report(VoiceFailed("$why"));
    }
  }
}

/// One utterance to Mistral, the audio inside its JSON.
class MistralSocket extends LiveSocket {
  MistralSocket._(super._channel);

  /// Opens one over [channel], returning once the service has taken it.
  static Future<MistralSocket> connect(
    WebSocketChannel channel, {
    String? context,
  }) async {
    final socket = MistralSocket._(channel);
    await socket.open(taken: (message) => message["type"] == "session.created");
    socket.send({
      "type": "session.update",
      "session": {
        "audio_format": {
          "encoding": "pcm_s16le",
          "sample_rate": LiveAudio.heardRate,
        },
        if (context != null) "context_bias": vocabularyOf(context),
      },
    });
    return socket;
  }

  /// The utterance so far.
  String get said => _said;
  var _said = "";

  /// [said], with [more] of it heard.
  String add(String more) => _said += more;

  @override
  void hear(Uint8List samples) =>
      send({"type": "input_audio.append", "audio": base64Encode(samples)});

  @override
  void endAudio() {
    send({"type": "input_audio.flush"});
    send({"type": "input_audio.end"});
  }

  @override
  bool get reusable => false;
}
