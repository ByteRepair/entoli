import "dart:async";

import "package:entoli_voice/android_voice.dart";
import "package:entoli_voice/voice_strategies.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(voiceChannel, null));

  /// What the platform says back, as `VoiceChannel` sends it.
  Future<void> told(String method, [Object? arguments]) async {
    await messenger.handlePlatformMessage(
      voiceChannel.name,
      voiceChannel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
  }

  /// The generation each utterance was handed over under.
  late List<int> handed;

  setUp(() {
    handed = [];
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      if (call.method == "speak") {
        handed.add((call.arguments as Map)["generation"] as int);
      }
      return null;
    });
  });

  test(
    "what the synthesiser cancels for a speaker let go is not the next one's",
    () async {
      final first = NativeTextToSpeech();
      await told("speechReady");
      await first.speak("One sentence.");
      await first.speak("And another.");
      await first.dispose();
      final cancelled = List.of(handed);

      final second = NativeTextToSpeech();
      final signals = <SpeechSignal>[];
      second.signals.listen(signals.add);
      await told("speechReady");
      await second.speak("A new reading.");
      await second.speak("Still going.");

      // AVSpeechSynthesizer reports the first speaker's utterances cancelled
      // only after the next speaker has started.
      for (final generation in cancelled) {
        await told("speechDone", generation);
      }

      expect(signals, isEmpty);
      expect(second.progress.value, 0);
      await second.dispose();
    },
  );
}
