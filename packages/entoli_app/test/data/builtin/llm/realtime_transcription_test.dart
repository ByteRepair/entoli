import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/openai_client.dart";
import "package:entoli_core/model/voice.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../../fakes.dart";

void main() {
  late FakeLiveDevices devices;
  late List<http.Request> requests;

  /// What the service waits for before it answers.
  Future<void>? answering;

  StreamingSession listen({int status = 201}) {
    devices = FakeLiveDevices();
    requests = [];
    return OpenAiClient(
      baseUrl: Uri.parse("https://example.test/v1"),
      apiKey: "sk-test",
      httpClient: MockClient((request) async {
        requests.add(request);
        await answering;
        return request.url.path.endsWith("client_secrets")
            ? http.Response(jsonEncode({"value": "ek_1"}), 200)
            : http.Response("answer", status);
      }),
    ).listen(devices, model: "gpt-live-transcribe", context: "Ask Nikolaos");
  }

  Future<StreamingSession> start() async {
    final session = listen();
    await session.open();
    return session;
  }

  setUp(() => answering = null);

  test("the call is made with a secret for a transcription", () async {
    final session = await start();
    addTearDown(session.dispose);

    expect(jsonDecode(requests.first.body)["session"], {
      "type": "transcription",
      "audio": {
        "input": {
          "transcription": {
            "model": "gpt-live-transcribe",
            "prompt": "Ask Nikolaos",
          },
        },
      },
    });
    expect(requests.last.url.path, "/v1/realtime/calls");
    expect(requests.last.headers["authorization"], "Bearer ek_1");
    expect(requests.last.headers["content-type"], "application/sdp");
    expect(requests.last.body, "offer over oai-events");
    expect(devices.calls.single.answer, "answer");
  });

  test("a call refused lets the microphone go", () async {
    await expectLater(listen(status: 500).open(), throwsA(anything));
    expect(devices.calls.single.closed, isTrue);
  });

  test("let go of while it connects, it lets the microphone go", () async {
    final answer = Completer<void>();
    answering = answer.future;
    final session = listen();
    final opened = expectLater(session.open(), throwsA(anything));
    await pumpEventQueue();
    await session.dispose();
    expect(devices.calls.single.closed, isTrue);
    answer.complete();
    await opened;
  });

  test("an utterance said before the last was written is waited for", () {
    fakeAsync((async) {
      late ListeningSession session;
      final events = <VoiceEvent>[];
      start().then((started) => session = started..events.listen(events.add));
      async.flushMicrotasks();
      final call = devices.calls.single;
      void written(String item, String said) {
        call.receive({
          "type": "conversation.item.input_audio_transcription.completed",
          "item_id": item,
          "transcript": said,
        });
        async.flushMicrotasks();
      }

      for (var said = 0; said < 2; said++) {
        session.setListening(true);
        session.setListening(false, finish: true);
        async.elapse(const Duration(seconds: 1));
      }
      written("a", "Fix the build.");
      expect((events.single as VoiceHeard).text, "Fix the build.");
      written("b", "Then push.");
      expect(events.last, isA<VoiceHeardOut>());

      session.dispose();
      async.flushMicrotasks();
    });
  });

  test("the device is let go as the user stops, for the last words", () async {
    final session = await start();
    addTearDown(session.dispose);
    final call = devices.calls.single;
    await session.setListening(true);
    await session.setListening(false, finish: true);
    expect(call.released, isTrue);
    expect(call.closed, isFalse);

    await session.setListening(true);
    expect(call.microphone, isTrue);
    expect(call.released, isFalse);
  });

  test("a commit of nothing said is not waited on", () {
    fakeAsync((async) {
      late ListeningSession session;
      final events = <VoiceEvent>[];
      start().then((started) => session = started..events.listen(events.add));
      async.flushMicrotasks();
      session.setListening(true);
      session.setListening(false, finish: true);
      async.elapse(const Duration(seconds: 1));
      devices.calls.single.receive({"type": "error", "error": {}});
      async.flushMicrotasks();
      expect(events.single, isA<VoiceHeardOut>());

      session.dispose();
      async.flushMicrotasks();
    });
  });

  test("what is said is one utterance, until the microphone shuts", () {
    fakeAsync((async) {
      late ListeningSession session;
      final events = <VoiceEvent>[];
      start().then((started) {
        session = started..events.listen(events.add);
        session.setListening(true);
      });
      async.flushMicrotasks();
      final call = devices.calls.single;
      expect(call.microphone, isTrue);

      const words = "conversation.item.input_audio_transcription";
      for (final more in ["Fix", " the"]) {
        call.receive({"type": "$words.delta", "item_id": "a", "delta": more});
      }
      async.flushMicrotasks();
      expect((events.last as VoiceHearing).text, "Fix the");

      session.setListening(false, finish: true);
      expect(call.microphone, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(jsonDecode(call.sent.single), {
        "type": "input_audio_buffer.commit",
      });
      call.receive({"type": "input_audio_buffer.committed", "item_id": "a"});
      call.receive({
        "type": "$words.completed",
        "item_id": "a",
        "transcript": "Fix the build.",
      });
      async.flushMicrotasks();
      expect((events[2] as VoiceHeard).text, "Fix the build.");
      expect(events.last, isA<VoiceHeardOut>());

      session.dispose();
      async.flushMicrotasks();
    });
  });
}
