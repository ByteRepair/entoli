import "dart:typed_data";

import "../../model/live_voice.dart";
import "live_socket.dart";

/// A [LiveSocket] that takes the microphone's samples.
abstract class SpeechSocket extends LiveSocket {
  SpeechSocket(super._channel);

  /// Sends [samples] of the microphone, at [LiveAudio.heardRate].
  void hear(Uint8List samples);

  /// Says the microphone shut, so what was heard is taken as finished without
  /// waiting for a silence that is not coming.
  void endAudio();

  /// Whether it can be spoken into again after [endAudio].
  bool get reusable;
}
