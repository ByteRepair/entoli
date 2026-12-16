import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/gemini_transcription.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";

import "../../../fakes.dart";
import "fake_socket.dart";

void main() {
  late List<FakeSocket> sockets;
  late FakeLiveAudio audio;
  late GeminiTranscription session;
  late List<VoiceEvent> events;

  /// What the service closes a socket with before taking its setup, if it does.
  String? refusal;

  /// Until the service lets a socket connect, where it takes its time.
  Completer<void>? connecting;

  FakeSocket dial(Uri _) {
    final socket = FakeSocket();
    if (connecting case final waiting?) socket.ready = waiting.future;
    sockets.add(socket);
    if (refusal == null) {
      socket.receive({"setupComplete": {}});
    } else {
      socket.drop(refusal);
    }
    return socket;
  }

  Future<void> start({String? context}) async {
    session = GeminiTranscription(
      audio,
      model: "gemini-transcribe",
      endpoint: Uri.parse("wss://example.test/live?key=k"),
      context: context,
      dial: dial,
    );
    events = [];
    session.events.listen(events.add);
    await session.open();
    await session.setListening(true);
  }

  setUp(() {
    sockets = [];
    refusal = null;
    connecting = null;
    audio = FakeLiveAudio();
  });
  tearDown(() => session.dispose());

  void content(FakeSocket socket, Map<String, dynamic> said) =>
      socket.receive({"serverContent": said});
  void hearing(FakeSocket socket, String text) => content(socket, {
    "interimInputTranscription": {"text": text},
  });
  void heard(FakeSocket socket, String text) => content(socket, {
    "inputTranscription": {"text": text},
  });

  test("it only listens, for the words already written", () async {
    await start(context: "Ask Nikolaos about the Entoli app");
    expect(audio.speaker, isFalse);
    expect(audio.microphone, isTrue);
    expect(sockets.single.sent.first["setup"], {
      "model": "models/gemini-transcribe",
      "generationConfig": {
        "responseModalities": ["TEXT"],
      },
      "inputAudioTranscription": {
        "customVocabulary": ["Nikolaos", "about", "Entoli"],
      },
    });

    audio.hear([1, 2]);
    await pumpEventQueue();
    expect(sockets.single.sent.last["realtimeInput"]["audio"], {
      "data": base64Encode([1, 2]),
      "mimeType": "audio/pcm;rate=16000",
    });
  });

  test("an utterance is heard as it is said, then settled", () async {
    await start();
    hearing(sockets.single, "Fix");
    hearing(sockets.single, "Fix the bill");
    heard(sockets.single, " Fix the build. ");
    // A noise taken for speech comes to nothing.
    hearing(sockets.single, "Uh");
    heard(sockets.single, "");
    await pumpEventQueue();

    expect(
      [
        for (final event in events)
          switch (event) {
            VoiceHearing(:final text) => "$text…",
            VoiceHeard(:final text) => text,
            _ => "$event",
          },
      ],
      ["Fix…", "Fix the bill…", "Fix the build.", "Uh…", "…"],
    );
  });

  test("shutting the microphone asks for the last words", () async {
    await start();
    await session.setListening(false, finish: true);
    expect(audio.microphone, isFalse);
    expect(sockets.single.sent.last, {
      "realtimeInput": {"audioStreamEnd": true},
    });
    await sockets.single.drop();
    await pumpEventQueue();
    expect(events.single, isA<VoiceHeardOut>());
  });

  test("it goes on in a new socket, the old one's words still heard", () async {
    await start();
    sockets.first.receive({"goAway": {}});
    await pumpEventQueue();
    expect(sockets, hasLength(2));

    heard(sockets.first, "Fix the build.");
    await sockets.first.drop();
    audio.hear([1, 2]);
    await pumpEventQueue();
    expect((events.single as VoiceHeard).text, "Fix the build.");
    expect(sockets.last.sent.last, contains("realtimeInput"));
  });

  test("a socket to end while nobody talks is not talked into again", () async {
    await start();
    await session.setListening(false, finish: true);
    sockets.single.receive({"goAway": {}});
    await pumpEventQueue();
    expect(sockets, hasLength(1));

    await session.setListening(true);
    await sockets.first.drop();
    await pumpEventQueue();
    expect(sockets, hasLength(2));
    expect(events, isEmpty);
  });

  test("a socket too slow to connect is given up on", () {
    fakeAsync((async) {
      connecting = Completer();
      Object? error;
      start().catchError((Object e) => error = e);
      async.elapse(const Duration(seconds: 15));
      expect(error, isNotNull);
      expect(sockets.single.closed, isTrue);
    });
  });

  test("let go of, it closes every socket and the microphone", () async {
    await start();
    sockets.first.receive({"goAway": {}});
    await pumpEventQueue();
    await session.dispose();
    expect(sockets.map((socket) => socket.closed), [true, true]);
    expect(audio.closed, isTrue);
  });

  test("a socket lost while listening says why", () async {
    await start();
    await sockets.single.drop("quota");
    await pumpEventQueue();
    expect((events.single as VoiceFailed).message, "quota");
  });

  test("a service that refuses has its microphone let go", () async {
    refusal = "no such model";
    await expectLater(
      start(),
      throwsA(
        isA<LiveFailure>().having((e) => e.message, "why", "no such model"),
      ),
    );
    expect(audio.closed, isTrue);
  });
}
