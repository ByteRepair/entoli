import "dart:convert";
import "dart:typed_data";

import "../../model/live_voice.dart";
import "live_socket.dart";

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
    required LiveDial dial,
  }) async {
    final socket = GeminiLiveSocket._(
      await LiveSocket.connected(dial(endpoint)),
    );
    await socket.open(
      hello: {"setup": setup},
      taken: (message) => message.containsKey("setupComplete"),
    );
    return socket;
  }

  @override
  void hear(Uint8List samples) => send({
    "realtimeInput": {
      "audio": {
        "data": base64Encode(samples),
        "mimeType": "audio/pcm;rate=${LiveAudio.heardRate}",
      },
    },
  });

  @override
  void endAudio() => send({
    "realtimeInput": {"audioStreamEnd": true},
  });

  @override
  bool get reusable => true;
}
