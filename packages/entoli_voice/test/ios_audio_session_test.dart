import "package:audioplayers/audioplayers.dart";
import "package:entoli_voice/ios_audio_session.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("record and the player ask for the same session", () {
    final ios = IosAudioSession.playerContext.iOS;
    expect(ios.category, AVAudioSessionCategory.playAndRecord);
    expect(
      {for (final o in ios.options) o.name},
      {for (final o in IosAudioSession.recordConfig.categoryOptions) o.name},
    );
  });
}
