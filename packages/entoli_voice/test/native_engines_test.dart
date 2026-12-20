import "package:entoli_voice/android_voice.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(voiceChannel, null));

  test("a device says which engines it has", () async {
    messenger.setMockMethodCallHandler(
      voiceChannel,
      (_) async => {"recognition": false, "speech": true},
    );
    final engines = await probeNativeEngines();
    expect(engines.recognition, isFalse);
    expect(engines.speech, isTrue);
  });

  test("a failed probe rules neither engine out", () async {
    messenger.setMockMethodCallHandler(
      voiceChannel,
      (_) async => throw PlatformException(code: "broken"),
    );
    final engines = await probeNativeEngines();
    expect(engines.recognition, isTrue);
    expect(engines.speech, isTrue);
  });

  test("no channel is no engines", () async {
    final engines = await probeNativeEngines();
    expect(engines.recognition, isFalse);
    expect(engines.speech, isFalse);
  });
}
