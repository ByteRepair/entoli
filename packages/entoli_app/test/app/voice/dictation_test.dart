import "dart:async";

import "package:entoli_app/app/composer.dart";
import "package:entoli_app/app/new_chat_session.dart";
import "package:entoli_app/app/read_aloud.dart";
import "package:entoli_app/app/voice/dictated_words.dart";
import "package:entoli_app/app/voice/dictation.dart";
import "package:entoli_app/app/voice/dictation_models.dart";
import "package:entoli_app/app/voice/microphone.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/providers.dart" show onDeviceModelsProvider;
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart";

/// Google, streaming to a session with nobody at the other end.
class _Streaming extends GoogleProvider implements StreamingTranscriptionModel {
  _Streaming(super._config);

  final session = _StreamingSession();
  String? context;

  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) =>
      id == streamingTranscriptionModel ? [this] : const [];

  @override
  ModelRef get ref => (providerId: id, modelId: streamingTranscriptionModel);

  @override
  ModelInfo get info => ModelInfo(id: streamingTranscriptionModel);

  @override
  StreamingSession listen(LiveDevices devices, {String? context}) {
    this.context = context;
    return session;
  }
}

class _StreamingSession extends FakeVoiceSession implements StreamingSession {
  /// Until the service answers, where it takes its time.
  Completer<void>? opening;

  @override
  Future<void> open() async => opening?.future;
}

class _Holder implements MicrophoneHolder {
  @override
  Future<void> handOver() async {}
}

void main() {
  late TestApp app;
  late ComposerModel model;

  setUp(() {
    app = TestApp.create(voiceModels: voiceModelIds);
    // Held for the test, as the page showing it would.
    app.container.listen(newChatSessionProvider, (_, _) {});
    model = app.container.read(newChatSessionProvider).composer;
  });
  tearDown(() => app.dispose());

  test("another session takes the microphone off it", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    await dictation.start();
    expect(dictation.state, isA<DictationListening>());

    await app.container.read(microphoneProvider).take(_Holder());
    expect(dictation.state, isA<DictationOff>());
    expect(app.voice.session!.disposed, isTrue);
  });

  test("stopped while it opens, it opens nothing", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    final loading = app.voice.loading = Completer();
    final starting = dictation.start();
    await app.voice.asked.future;
    await dictation.stop();
    loading.complete();
    await starting;
    expect(app.voice.session!.listening, isFalse);
    expect(app.voice.session!.disposed, isTrue);
  });

  test("another session takes the microphone while it opens", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    final loading = app.voice.loading = Completer();
    final starting = dictation.start();
    await app.voice.asked.future;

    await app.container.read(microphoneProvider).take(_Holder());
    loading.complete();
    await starting;
    expect(dictation.isOn, isFalse);
    expect(app.voice.session!.disposed, isTrue);
  });

  test("voice mode and it end each other", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    final seat = app.container.read(voiceSeatProvider.notifier);
    await dictation.start();
    final dictated = app.voice.session!;
    await seat.open(null);
    expect(dictation.isOn, isFalse);
    expect(dictated.disposed, isTrue);
    expect(app.voice.session!.listening, isTrue);

    final talked = app.voice.session!;
    await dictation.start();
    expect(app.container.read(voiceSeatProvider), isNull);
    expect(talked.disposed, isTrue);
    expect(dictation.state, isA<DictationListening>());
  });

  test("the microphone is handed over once it is let go", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    await dictation.start();
    final session = app.voice.session!;
    final closing = session.disposing = Completer();
    addTearDown(() => closing.isCompleted ? null : closing.complete());

    unawaited(dictation.cancel());
    var taken = false;
    final taking = app.container
        .read(microphoneProvider)
        .take(_Holder())
        .then((_) => taken = true);
    await pumpEventQueue();
    expect(taken, isFalse);
    closing.complete();
    await taking;
  });

  test("a message read aloud shuts the microphone", () async {
    await app.pickVoiceModels();
    final dictation = model.dictation!;
    await dictation.start();
    final session = app.voice.session!;
    await app.container.read(readAloudProvider.notifier).toggle("m", "Hi.");
    expect(dictation.isOn, isFalse);
    expect(session.listening, isFalse);
  });

  group("a provider that streams", () {
    late _Streaming google;

    Future<void> pick(VoiceStyle style) async {
      final config = GoogleProvider.preset.copyWith(id: "google");
      google = _Streaming(config);
      final realtime = style == VoiceStyle.realtime;
      await app.seedSettings(
        AppSettings(
          llmProviders: [config],
          voiceStyle: style,
          voiceLiveProviderId: realtime ? "google" : null,
          voiceRecognitionProviderId: realtime ? null : "google",
        ),
      );
      app.backend.providers = () => [google];
    }

    Future<void> dictate(VoiceStyle style) async {
      await pick(style);
      await model.dictation!.start();
    }

    for (final style in VoiceStyle.values) {
      test("is dictated to as ${style.name} has it picked", () async {
        model.field.edit("Ask Nikolaos", 12);
        await dictate(style);
        expect(app.container.read(dictationReadyProvider), isTrue);
        expect(google.session.listening, isTrue);
        expect(google.context, "Ask Nikolaos");
        expect(app.voice.session, isNull);
      });
    }

    test("is dictated to on Automatic, with nothing picked", () async {
      final config = GoogleProvider.preset.copyWith(id: "google");
      google = _Streaming(config);
      await app.seedSettings(AppSettings(llmProviders: [config]));
      app.backend.providers = () => [google];
      await model.dictation!.start();
      expect(google.session.listening, isTrue);
    });

    test("a listener picked on this device keeps it here", () async {
      final config = GoogleProvider.preset.copyWith(id: "google");
      google = _Streaming(config);
      await app.seedSettings(AppSettings(llmProviders: [config]));
      app.backend.providers = () => [
        google,
        app.container.read(onDeviceModelsProvider),
      ];
      await app.pickVoiceModels();
      await model.dictation!.start();
      expect(google.session.listening, isFalse);
      expect(app.voice.session, isNotNull);
    });

    test("lets the microphone go at once, stopped while it opens", () async {
      await pick(VoiceStyle.realtime);
      final opening = google.session.opening = Completer();
      final starting = model.dictation!.start();
      await pumpEventQueue();
      await model.dictation!.stop();
      expect(google.session.disposed, isTrue);
      opening.complete();
      await starting;
      expect(google.session.listening, isFalse);
    });

    test("failing to close does not keep the microphone", () async {
      await dictate(VoiceStyle.realtime);
      final closing = google.session.disposing = Completer();
      final cancelled = model.dictation!.cancel();
      await pumpEventQueue();
      closing.completeError("stuck");
      await cancelled;
      await app.container.read(microphoneProvider).take(_Holder());
    });

    test("has its words in the field as they are said", () async {
      model.field.edit("Please push.", 6);
      await dictate(VoiceStyle.realtime);
      google.session.hearing("fix the bill");
      await pumpEventQueue();
      expect(model.field.text, "Please fix the bill push.");
      google.session.hearing("fix the build and");
      google.session.hear("fix the build, then");
      google.session.hearing("maybe");
      await pumpEventQueue();
      expect(model.field.text, "Please fix the build, then maybe push.");

      // What was heard stays where nothing more comes.
      await model.dictation!.cancel();
      expect(model.field.text, "Please fix the build, then maybe push.");
    });
  });

  group("dictated words", () {
    late DictatedWords words;
    setUp(() => words = DictatedWords(model.field));

    test("settling leave a caret moved since where it is", () {
      words.hearing("Fix the bill");
      model.field.edit("Fix the bill now", 16);
      words.heard("Fix the build.");
      expect(model.field.text, "Fix the build. now");
      expect(model.field.caret, 18);
    });

    test("edited since are the user's", () {
      words.hearing("Fix the bill");
      model.field.edit("Fix a bill", 10);
      words.heard("Fix the build.");
      expect(model.field.text, "Fix a bill");
      words.heard("Thanks.");
      expect(model.field.text, "Fix a bill Thanks.");
    });

    test("heard as nothing after all are taken out", () {
      model.field.edit("Hi", 2);
      words.hearing("uh");
      words.hearing("");
      expect(model.field.text, "Hi");

      // The next go where the user is by then.
      model.field.edit("", 0);
      words.heard("Fix it.");
      expect(model.field.text, "Fix it.");
    });

    test("are told what is written before them, the last of it", () {
      expect(words.context, isNull);
      model.field.edit("Ask Nikolaos", 12);
      words.hearing("about it");
      expect(words.context, "Ask Nikolaos");

      words.settle();
      model.field.edit("word " * 200, 1000);
      expect(words.context!.length, lessThanOrEqualTo(400));
      expect(words.context, startsWith("word "));
    });
  });

  test("dictated words are spaced off what is either side", () {
    expect(wordsInserted("", 0, "Hi."), (text: "Hi.", caret: 3));
    expect(wordsInserted("ab", 1, "Hi."), (text: "a Hi. b", caret: 6));
    expect(wordsInserted("a b", 1, "Hi."), (text: "a Hi. b", caret: 5));
  });
}
