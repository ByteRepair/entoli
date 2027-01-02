import "dart:async";

import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/data/model_host/model_process.dart";
import "package:entoli_voice/android_voice.dart";
import "package:entoli_voice/voice_strategies.dart"
    show SpeechFailed, SpeechSignal, SpeechSilent;
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart"
    show TinyAsrModel, nativeSpeech, recognitionModels, speechModels;

import "../fakes.dart";

// The channel has no implementation on a test host, so tests install a mock and
// drive it through `handlePlatformMessage` — the same door Kotlin's `send`
// knocks on.
const channel = MethodChannel("agent_chat/voice");

void main() {
  final invoked = <MethodCall>[];

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          invoked.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    invoked.clear();
  });

  Future<void> incoming(String method, [Object? arguments]) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );

  /// The generation the last sentence was handed over under: speakers share
  /// one count across the process, so no test can know it in advance.
  int generation() =>
      invoked
              .lastWhere((call) => call.method == "speak")
              .arguments["generation"]
          as int;

  Future<(NativeSpeechRecognizer, List<VoiceEvent>)> listening(
    WidgetTester tester,
  ) async {
    final recognizer = NativeSpeechRecognizer();
    addTearDown(recognizer.dispose);
    final events = <VoiceEvent>[];
    recognizer.events.listen(events.add);
    await recognizer.setListening(true);
    await tester.pump();
    return (recognizer, events);
  }

  testWidgets("what is heard arrives; an empty result is nothing", (
    tester,
  ) async {
    final (recognizer, events) = await listening(tester);

    await incoming("heard", "hello there");
    await incoming("heard", "   ");
    await tester.pump();

    expect(
      events.single,
      isA<VoiceHeard>().having((e) => e.text, "text", "hello there"),
    );
  });

  /// A silent room, reported long enough for the gate to have measured it.
  Future<void> room(double rms) async {
    for (var i = 0; i < 10; i++) {
      await incoming("rms", rms);
    }
  }

  testWidgets("what the service reports is judged against the person", (
    tester,
  ) async {
    final (recognizer, events) = await listening(tester);

    // The whole of the rule is unit-tested over `LoudnessGate`; what this is
    // for is that the three channel methods reach it at all.
    await room(0.0);
    await incoming("rms", 20.0);
    await incoming("heard", "somebody talking");
    await tester.pump();
    expect(events.whereType<VoiceHeard>().single.text, "somebody talking");

    // Well clear of the room, and a quarter of what this person sounds like.
    await incoming("rms", 5.0);
    await incoming("heard", "the next room over");
    await tester.pump();
    expect(events.whereType<VoiceHeard>().length, 1);
  });

  testWidgets("a session opens shut, and something has to ask", (tester) async {
    final recognizer = NativeSpeechRecognizer();
    addTearDown(recognizer.dispose);
    await tester.pump();

    // Opening at the door and closing again flashes the mic for nothing.
    expect(invoked, isEmpty);

    await recognizer.setListening(true);
    expect(invoked.single.arguments, {
      "on": true,
      "finish": false,
      "language": null,
    });
  });

  testWidgets("the language rides on every open: each one is a new request", (
    tester,
  ) async {
    final recognizer = NativeSpeechRecognizer(language: "el-GR");
    addTearDown(recognizer.dispose);

    await recognizer.setListening(true);
    await recognizer.setListening(false);
    await recognizer.setListening(true);

    expect(
      invoked
          .where((c) => c.arguments["on"] == true)
          .map((c) => c.arguments["language"]),
      ["el-GR", "el-GR"],
    );
  });

  testWidgets(
    "releasing the talk button asks for the sentence it was held for",
    (tester) async {
      final (recognizer, events) = await listening(tester);

      await recognizer.setListening(false, finish: true);
      // No language on the way out: shutting a microphone cannot change it.
      expect(invoked.last.arguments, {"on": false, "finish": true});

      // The gate is not asked: a held button is not second-guessed by loudness.
      await room(0.0);
      await incoming("rms", 0.5);
      await incoming("heard", "what was said while it was held");
      await tester.pump();
      expect(
        events.whereType<VoiceHeard>().single.text,
        "what was said while it was held",
      );
    },
  );

  testWidgets("a recognition error fails the listener", (tester) async {
    final (recognizer, events) = await listening(tester);

    await incoming("recognitionError", "Recognition failed (error 7).");
    await tester.pump();

    expect(
      events.single,
      isA<VoiceFailed>().having(
        (e) => "${e.message}",
        "message",
        "Recognition failed (error 7).",
      ),
    );
  });

  testWidgets("speech waits until the engine says it can speak", (
    tester,
  ) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    await tester.pump();

    await tts.speak("held");
    expect(
      invoked.where((call) => call.method == "speak"),
      isEmpty,
      reason: "an engine that has not answered holds everything",
    );

    await incoming("speechReady");
    await tester.pump();

    final speak = invoked.lastWhere((call) => call.method == "speak");
    expect(speak.arguments, {
      "text": "held",
      "generation": generation(),
      "rate": 1.0,
    });
  });

  testWidgets("a second sentence does not rewind the one being said", (
    tester,
  ) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    await tester.pump();
    await incoming("speechReady");

    await tts.speak("aaaa");
    await tester.pump(const Duration(milliseconds: 300));
    await tts.speak("bbbb");
    await tester.pump(const Duration(milliseconds: 100));

    // Four ticks of a hundred milliseconds is more than the four characters of
    // the sentence being said, which is all of it and the half that is left.
    expect(tts.progress.value, closeTo(4 / 8, 0.01));
  });

  testWidgets("progress counts faster at a faster rate", (tester) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    await tester.pump();
    await incoming("speechReady");

    await tts.setRate(2);
    await tts.speak("aaaaaaaa");
    await tester.pump(const Duration(milliseconds: 150));

    // One tick of a hundred milliseconds, two characters for each the rate is
    // off the engine's own.
    expect(tts.progress.value, closeTo(100 * 2 / 60 / 8, 0.01));
  });

  testWidgets("every done counts its utterance down to silence", (
    tester,
  ) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    final signals = <SpeechSignal>[];
    tts.signals.listen(signals.add);
    await tester.pump();

    await incoming("speechReady");
    await tts.speak("one");
    await tts.speak("two");
    await tester.pump();

    await incoming("speechDone", generation());
    expect(signals, isEmpty, reason: "the queue still holds a sentence");

    await incoming("speechDone", generation());
    await tester.pump();
    expect(signals, [const SpeechSilent()]);
  });

  testWidgets("a done naming a stopped batch is not counted", (tester) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    final signals = <SpeechSignal>[];
    tts.signals.listen(signals.add);
    await tester.pump();

    await incoming("speechReady");
    await tts.speak("interrupted mid-word");
    final stopped = generation();
    await tts.stop();
    await tester.pump();

    await incoming("speechDone", stopped);
    await tester.pump();
    expect(signals, isEmpty);

    await tts.speak("after");
    expect(generation(), isNot(stopped));
    await incoming("speechDone", generation());
    await tester.pump();
    expect(signals, [const SpeechSilent()]);
  });

  testWidgets("shut with nothing said, it has no more to hand over", (
    tester,
  ) async {
    final listener = NativeSpeechRecognizer();
    addTearDown(listener.dispose);
    final events = <VoiceEvent>[];
    listener.events.listen(events.add);
    await listener.setListening(true);
    await listener.setListening(false, finish: true);
    await incoming("heardOut");
    await tester.pump();
    expect(events.single, isA<VoiceHeardOut>());
  });

  testWidgets("one dropped utterance is not a broken engine", (tester) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    final signals = <SpeechSignal>[];
    tts.signals.listen(signals.add);
    await tester.pump();

    await incoming("speechReady");
    await tts.speak("flaky");
    final batch = generation();
    await incoming("speechUtteranceError", batch);
    await tester.pump();
    expect(signals, [
      const SpeechSilent(),
    ], reason: "the queue drained around the failure");

    // A success clears the count, so failures straddling one are tolerated.
    await tts.speak("fine");
    await incoming("speechDone", batch);
    await tts.speak("flaky again");
    await incoming("speechUtteranceError", batch);
    await tester.pump();
    expect(signals.whereType<SpeechFailed>(), isEmpty);

    // Three failures in a row with nothing heard between them are said.
    await tts.speak("one");
    await tts.speak("two");
    await tts.speak("three");
    for (var i = 0; i < 3; i++) {
      await incoming("speechUtteranceError", batch);
    }
    await tester.pump();

    expect(
      "${signals.whereType<SpeechFailed>().single.message}",
      "Speech playback keeps failing.",
    );
  });

  testWidgets("a refusal from a batch a stop let go is not the next one's", (
    tester,
  ) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    final signals = <SpeechSignal>[];
    tts.signals.listen(signals.add);
    final refused = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          invoked.add(call);
          if (call.method == "speak" && call.arguments["text"] == "first") {
            await refused.future;
            throw PlatformException(code: "refused");
          }
          return null;
        });
    await tester.pump();
    await incoming("speechReady");

    final stale = tts.speak("first");
    await tester.pump();
    await tts.stop();
    await tts.speak("second");
    refused.complete();
    await stale;
    await tester.pump();

    expect(
      signals,
      isEmpty,
      reason: "the sentence the engine holds now is still being said",
    );
  });

  testWidgets("an engine that never starts is said, not waited for", (
    tester,
  ) async {
    final tts = NativeTextToSpeech();
    addTearDown(tts.dispose);
    final signals = <SpeechSignal>[];
    tts.signals.listen(signals.add);

    await tts.speak("nobody will say this");
    await tester.pump(const Duration(seconds: 5));

    expect(signals.whereType<SpeechFailed>(), isNotEmpty);
  });

  // A downloaded model runs sherpa and a sentinel the system engines; the
  // native path never asks the store, so only the sherpa path can refuse. The
  // sentinel's dispatch is untested here: its first act is the microphone
  // grant, and `record` has no test-host implementation to answer it.
  final sherpaRecognition = recognitionModels.firstWhere(
    (m) => m is! TinyAsrModel,
  );
  final sherpaSpeech = speechModels.first;

  testWidgets("a pick is the store's to answer, either half", (tester) async {
    final voice = AndroidVoice(
      FakeVoiceModelStore(),
      "/cache",
      const InAppModelProcess(),
    );
    await expectLater(
      voice.start(
        hearing: HearOnDevice(sherpaRecognition),
        speaking: SpeakOnDevice(nativeSpeech),
      ),
      throwsA(
        isA<LiveFailure>().having(
          (e) => "${e.message}",
          "message",
          contains("not downloaded"),
        ),
      ),
    );
    await expectLater(
      voice.start(speaking: SpeakOnDevice(sherpaSpeech)),
      throwsA(
        isA<LiveFailure>().having(
          (e) => "${e.message}",
          "message",
          contains("not downloaded"),
        ),
      ),
    );
  });
}
