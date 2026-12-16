import "dart:convert";

import "package:entoli_core/agent/llm/mistral_transcription.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../../fakes.dart";
import "fake_socket.dart";

void main() {
  late List<FakeSocket> sockets;
  late List<http.Request> requests;
  late List<String> dialled;
  late FakeLiveAudio audio;
  late MistralTranscription session;
  late List<VoiceEvent> events;

  setUp(() async {
    sockets = [];
    requests = [];
    audio = FakeLiveAudio();
    session = MistralTranscription(
      audio,
      model: "voxtral",
      context: "Ask Nikolaos",
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            "client_secret": {"value": "rt_1"},
          }),
          201,
        );
      }),
      baseUrl: Uri.parse("https://example.test/v1"),
      headers: {"authorization": "Bearer k"},
      dial: (endpoint, {protocols}) async {
        dialled = ["$endpoint", ...?protocols];
        final socket = FakeSocket()..receive({"type": "session.created"});
        sockets.add(socket);
        return socket;
      },
    );
    events = [];
    session.events.listen(events.add);
    await session.open();
    await session.setListening(true);
  });
  tearDown(() => session.dispose());

  void say(FakeSocket socket, String more) =>
      socket.receive({"type": "transcription.text.delta", "text": more});

  test("a socket is opened with a token made for it", () {
    expect(requests.single.url.path, "/v1/client/sessions");
    expect(requests.single.headers["authorization"], "Bearer k");
    expect(dialled, [
      "wss://example.test/v1/audio/transcriptions/realtime?model=voxtral",
      "realtime",
      "rt_1",
    ]);
    expect(sockets.single.sent.single["session"], {
      "audio_format": {"encoding": "pcm_s16le", "sample_rate": 16000},
      "context_bias": ["Nikolaos"],
    });
  });

  test("what is said is one utterance, until the microphone shuts", () async {
    audio.hear([1, 2]);
    await pumpEventQueue();
    expect(sockets.single.sent.last, {
      "type": "input_audio.append",
      "audio": base64Encode([1, 2]),
    });
    say(sockets.single, "Fix");
    say(sockets.single, " the build.");

    await session.setListening(false, finish: true);
    expect(audio.released, isTrue);
    expect(sockets.single.sent.last["type"], "input_audio.end");
    sockets.single.receive({"type": "transcription.done"});
    await pumpEventQueue();

    expect((events[1] as VoiceHearing).text, "Fix the build.");
    expect((events[2] as VoiceHeard).text, "Fix the build.");
    expect(events.last, isA<VoiceHeardOut>());
  });

  test("opened again, what is said waits for the next socket", () async {
    await session.setListening(false, finish: true);
    await session.setListening(true);
    audio.hear([3, 4]);
    await pumpEventQueue();
    expect(sockets, hasLength(2));
    expect(sockets.first.sent.last["type"], "input_audio.end");
    expect(sockets.last.sent.last["audio"], base64Encode([3, 4]));
  });

  test("shut before the next socket opened, what was said is ended", () async {
    await session.setListening(false, finish: true);
    await session.setListening(true);
    audio.hear([3, 4]);
    await session.setListening(false, finish: true);
    await pumpEventQueue();
    expect(sockets.last.sent.skip(1), [
      {
        "type": "input_audio.append",
        "audio": base64Encode([3, 4]),
      },
      {"type": "input_audio.flush"},
      {"type": "input_audio.end"},
    ]);
  });

  test("is heard out once every utterance is, not the first", () async {
    await session.setListening(false, finish: true);
    await session.setListening(true);
    await pumpEventQueue();
    await session.setListening(false, finish: true);
    sockets.first.receive({"type": "transcription.done"});
    await pumpEventQueue();
    expect(events, isNot(contains(isA<VoiceHeardOut>())));

    say(sockets.last, "Thanks.");
    sockets.last.receive({"type": "transcription.done"});
    await pumpEventQueue();
    expect((events[events.length - 2] as VoiceHeard).text, "Thanks.");
    expect(events.last, isA<VoiceHeardOut>());
  });
}
