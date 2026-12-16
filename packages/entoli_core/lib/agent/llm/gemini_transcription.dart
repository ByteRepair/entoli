import "dart:async";
import "dart:typed_data";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/voice.dart";
import "gemini_live_socket.dart";
import "socket_transcription.dart";
import "transcription_context.dart";

/// Gemini's Live API writing down what it hears and answering nothing.
class GeminiTranscription extends SocketTranscription<GeminiLiveSocket> {
  GeminiTranscription(
    super._audio, {
    required this._model,
    required this._endpoint,
    this._context,
    this._dial = WebSocketChannel.connect,
  });

  final String _model;
  final Uri _endpoint;
  final String? _context;
  final Dial _dial;

  @override
  Future<GeminiLiveSocket> connect() => GeminiLiveSocket.connect(
    _endpoint,
    setup: {
      "model": "models/$_model",
      "generationConfig": {
        "responseModalities": ["TEXT"],
      },
      // It takes text only to rewrite it, so the context is its words.
      "inputAudioTranscription": {
        if (_context case final context?) "customVocabulary": wordsOf(context),
      },
    },
    dial: _dial,
  );

  @override
  void hear(GeminiLiveSocket socket, Uint8List samples) => socket.hear(samples);

  @override
  bool endAudio(GeminiLiveSocket socket) {
    socket.endAudio();
    return true;
  }

  @override
  void read(GeminiLiveSocket socket, Map<String, dynamic> message) {
    // The service ends a socket after ten minutes, saying so first.
    if (message.containsKey("goAway") && listening) unawaited(renew());
    final content = message["serverContent"];
    if (content case {"interimInputTranscription": {"text": final String t}}) {
      report(VoiceHearing(t.trim()));
    }
    if (content case {"inputTranscription": final Map said}) {
      report(VoiceEvent.settled("${said["text"] ?? ""}"));
    }
  }
}
