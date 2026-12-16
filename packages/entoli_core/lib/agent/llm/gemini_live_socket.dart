import "dart:convert";
import "dart:typed_data";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/live_voice.dart";
import "live_socket.dart";

typedef Dial = WebSocketChannel Function(Uri endpoint);

/// A socket to Gemini's Live API, the audio inside its JSON.
class GeminiLiveSocket extends LiveSocket {
  GeminiLiveSocket._(super._channel);

  static const path =
      "/ws/google.ai.generativelanguage.v1beta.GenerativeService"
      ".BidiGenerateContent";

  /// Opens a socket under [setup], returning once the service has taken that.
  static Future<GeminiLiveSocket> connect(
    Uri endpoint, {
    required Map<String, dynamic> setup,
    required Dial dial,
  }) async {
    final socket = GeminiLiveSocket._(dial(endpoint));
    await socket.open(
      hello: {"setup": setup},
      taken: (message) => message.containsKey("setupComplete"),
    );
    return socket;
  }

  /// [samples] of the microphone, at [LiveAudio.heardRate].
  void hear(Uint8List samples) => send({
    "realtimeInput": {
      "audio": {
        "data": base64Encode(samples),
        "mimeType": "audio/pcm;rate=${LiveAudio.heardRate}",
      },
    },
  });

  /// Says the microphone shut, so the service takes what it heard as finished
  /// without waiting for a silence that is not coming.
  void endAudio() => send({
    "realtimeInput": {"audioStreamEnd": true},
  });
}
