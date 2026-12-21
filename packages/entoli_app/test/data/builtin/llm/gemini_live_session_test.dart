import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/gemini_live_session.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";

import "../../../fakes.dart";
import "fake_socket.dart";

void main() {
  late List<FakeSocket> sockets;

  /// Whether the service takes a socket's setup by itself.
  late bool answers;
  late FakeLiveAudio audio;
  late GeminiLiveSession session;
  late List<LiveEvent> events;

  /// Dials, and has the service take the setup of each socket as it is sent.
  Future<FakeSocket> dial(Uri _, {List<String>? protocols}) async {
    final socket = FakeSocket();
    sockets.add(socket);
    if (answers) scheduleMicrotask(() => socket.receive({"setupComplete": {}}));
    return socket;
  }

  setUp(() async {
    sockets = [];
    answers = true;
    audio = FakeLiveAudio();
    session = GeminiLiveSession(
      audio,
      model: "gemini-live",
      voice: "Kore",
      endpoint: Uri.parse("wss://example.test/live?key=k"),
      dial: dial,
    );
    events = [];
    session.events.listen(events.add);
    await session.open("Be brief.");
  });

  tearDown(() => session.close());

  /// Everything sent since the setup.
  List<Map<String, dynamic>> said() => sockets.last.sent.skip(1).toList();

  Map<String, dynamic> turn(Map<String, dynamic> content) => {
    "serverContent": content,
  };

  test("the conversation is set up with the model, the voice, the "
      "instructions and the tools", () {
    final setup = sockets.last.sent.single["setup"] as Map;
    expect(setup["model"], "models/gemini-live");
    expect(setup["generationConfig"], {
      "responseModalities": ["AUDIO"],
      "speechConfig": {
        "voiceConfig": {
          "prebuiltVoiceConfig": {"voiceName": "Kore"},
        },
      },
    });
    expect(setup["systemInstruction"], {
      "parts": [
        {"text": "Be brief."},
      ],
    });
    expect(((setup["tools"] as List).single as Map)["functionDeclarations"], [
      {
        "name": HandOffTool.name,
        "description": HandOffTool.description,
        "parameters": HandOffTool.schema,
      },
      {
        "name": AnswerTool.name,
        "description": AnswerTool.description,
        "parameters": AnswerTool.schema,
      },
      {"name": SendNowTool.name, "description": SendNowTool.description},
      {"name": SilenceTool.name, "description": SilenceTool.description},
    ]);
    expect(setup["inputAudioTranscription"], isEmpty);
    expect(setup["outputAudioTranscription"], isEmpty);
  });

  test("what the microphone hears is sent as it comes", () async {
    audio.hear([1, 2, 3, 4]);
    await pumpEventQueue();

    expect(said().single, {
      "realtimeInput": {
        "audio": {
          "data": base64Encode([1, 2, 3, 4]),
          "mimeType": "audio/pcm;rate=16000",
        },
      },
    });
  });

  test("shutting the microphone tells the service the audio stopped", () {
    session.setMicrophone(true);
    expect(audio.microphone, isTrue);
    session.setMicrophone(false, finish: true);

    expect(audio.microphone, isFalse);
    expect(audio.released, isFalse, reason: "the voice plays beside it");
    expect(said().single, {
      "realtimeInput": {"audioStreamEnd": true},
    });
  });

  test("an answer is played as it arrives, and kept with what it "
      "answered", () async {
    sockets.last
      ..receive(
        turn({
          "inputTranscription": {"text": "How are "},
        }),
      )
      ..receive(
        turn({
          "inputTranscription": {"text": "you?"},
        }),
      )
      ..receive(
        turn({
          "modelTurn": {
            "parts": [
              {
                "inlineData": {
                  "mimeType": "audio/pcm;rate=24000",
                  "data": base64Encode([5, 6]),
                },
              },
            ],
          },
          "outputTranscription": {"text": "Well, "},
        }),
      )
      ..receive(
        turn({
          "outputTranscription": {"text": "thanks."},
        }),
      )
      ..receive(turn({"turnComplete": true}));
    await pumpEventQueue();

    expect(audio.played.single, [5, 6]);
    expect(events, hasLength(2));
    expect(events.whereType<VoiceSpeaking>().single.speaking, isTrue);
    final answered = events.whereType<Answered>().single;
    expect(answered.heard, "How are you?");
    expect(answered.said, "Well, thanks.");
  });

  test("a hand-off's report answers the call", () {
    session.report(
      "The agent has started on it.",
      to: const HandedOff("call-1", heard: ""),
    );
    expect(said().single, {
      "toolResponse": {
        "functionResponses": [
          {
            "id": "call-1",
            "name": HandOffTool.name,
            "response": {"result": "The agent has started on it."},
          },
        ],
      },
    });
  });

  test("silence is answered with a mark not to speak on it", () async {
    sockets.last
      ..receive(
        turn({
          "inputTranscription": {"text": "Just thinking aloud."},
        }),
      )
      ..receive({
        "toolCall": {
          "functionCalls": [
            {"id": "call-2", "name": SilenceTool.name, "args": {}},
          ],
        },
      })
      ..receive(turn({"turnComplete": true}));
    await pumpEventQueue();

    expect(said().single, {
      "toolResponse": {
        "functionResponses": [
          {
            "id": "call-2",
            "name": SilenceTool.name,
            "response": {"result": SilenceTool.result, "scheduling": "SILENT"},
          },
        ],
      },
    });
    final answered = events.whereType<Answered>().single;
    expect((answered.heard, answered.said), ("Just thinking aloud.", ""));
  });

  test("what came of the agent's work is told as text", () {
    session.report("The build is fixed.");

    expect(said().single, {
      "realtimeInput": {"text": "The build is fixed."},
    });
  });

  test("an answer spoken over stops playing and is not kept, its question "
      "left for the next", () async {
    sockets.last
      ..receive(
        turn({
          "inputTranscription": {"text": "Tell me a story."},
        }),
      )
      ..receive(
        turn({
          "outputTranscription": {"text": "Once upon"},
        }),
      )
      ..receive(turn({"interrupted": true}))
      ..receive(turn({"turnComplete": true}))
      ..receive(
        turn({
          "inputTranscription": {"text": " A short one."},
        }),
      )
      ..receive(
        turn({
          "outputTranscription": {"text": "The end."},
        }),
      )
      ..receive(turn({"turnComplete": true}));
    await pumpEventQueue();

    expect(audio.hushed, 1);
    final answered = events.whereType<Answered>().single;
    expect(answered.heard, "Tell me a story. A short one.");
    expect(answered.said, "The end.");
  });

  test("an answer hushed here plays no more of itself", () async {
    sockets.last.receive(
      turn({
        "outputTranscription": {"text": "Once upon"},
      }),
    );
    await pumpEventQueue();
    session.hush();
    sockets.last
      ..receive(
        turn({
          "modelTurn": {
            "parts": [
              {
                "inlineData": {
                  "data": base64Encode([7, 8]),
                },
              },
            ],
          },
        }),
      )
      ..receive(turn({"turnComplete": true}));
    await pumpEventQueue();

    expect(audio.played, isEmpty);
    expect(events.whereType<Answered>(), isEmpty);
  });

  test(
    "a socket the service ends is taken up again where it said how",
    () async {
      sockets.last.receive({
        "sessionResumptionUpdate": {"newHandle": "handle-1", "resumable": true},
      });
      await pumpEventQueue();
      final first = sockets.last;
      await first.drop();
      await pumpEventQueue();

      expect(sockets, hasLength(2));
      expect((sockets.last.sent.single["setup"] as Map)["sessionResumption"], {
        "handle": "handle-1",
      });
      expect(events, isEmpty);

      session.report("Still here.");
      expect(first.sent, hasLength(1));
      expect(said().single, {
        "realtimeInput": {"text": "Still here."},
      });
    },
  );

  test("what is said between two sockets waits for the next", () async {
    sockets.last.receive({
      "sessionResumptionUpdate": {"newHandle": "handle-1"},
    });
    await pumpEventQueue();
    answers = false;
    await sockets.last.drop();
    await pumpEventQueue();
    session.report("It is done.");

    sockets.last.receive({"setupComplete": {}});
    await pumpEventQueue();
    expect(said().single, {
      "realtimeInput": {"text": "It is done."},
    });
  });

  test("a microphone that is lost ends it, saying why", () async {
    audio.loseMicrophone("Something else has the microphone.");
    await pumpEventQueue();

    final ended = events.single as LiveEnded;
    expect("${ended.error}", "Something else has the microphone.");
  });

  test("the last socket closing while the next opens ends nothing", () async {
    sockets.last.receive({
      "sessionResumptionUpdate": {"newHandle": "handle-1"},
    });
    await pumpEventQueue();
    final first = sockets.last;
    answers = false;
    first.receive({
      "goAway": {"timeLeft": "5s"},
    });
    await pumpEventQueue();
    expect(sockets, hasLength(2));

    await first.drop();
    await pumpEventQueue();
    expect(events, isEmpty);

    sockets.last.receive({"setupComplete": {}});
    await pumpEventQueue();
    session.report("Still here.");
    expect(said().single, {
      "realtimeInput": {"text": "Still here."},
    });
    expect(events, isEmpty);
  });

  test("closed while it connects, it lets that socket go", () async {
    answers = false;
    final late = GeminiLiveSession(
      FakeLiveAudio(),
      model: "gemini-live",
      endpoint: Uri.parse("wss://example.test/live"),
      dial: dial,
    );
    final opening = late.open("Be brief.");
    await pumpEventQueue();
    await late.close();
    sockets.last.receive({"setupComplete": {}});

    await expectLater(opening, throwsA(LiveFailure.over));
    expect(sockets.last.closed, isTrue);
  });

  group("a hand-off goes with the user's words", () {
    const call = {
      "toolCall": {
        "functionCalls": [
          {"id": "call-1", "name": HandOffTool.name, "args": {}},
        ],
      },
    };
    Map<String, dynamic> heard(String text) => turn({
      "inputTranscription": {"text": text},
    });

    /// A session of the fake clock's own, so its waiting is that clock's.
    (GeminiLiveSession, List<LiveEvent>) opened(FakeAsync async) {
      final held = GeminiLiveSession(
        FakeLiveAudio(),
        model: "gemini-live",
        endpoint: Uri.parse("wss://example.test/live"),
        dial: dial,
      );
      final events = <LiveEvent>[];
      held.events.listen(events.add);
      unawaited(held.open("Be brief."));
      async.flushMicrotasks();
      return (held, events);
    }

    test("written down after it", () {
      fakeAsync((async) {
        final (held, events) = opened(async);
        sockets.last.receive(call);
        async.flushMicrotasks();
        expect(events, isEmpty);

        sockets.last.receive(heard("Fix the "));
        sockets.last.receive(heard("build."));
        async.elapse(const Duration(milliseconds: 500));
        final handed = events.single as HandedOff;
        expect(handed.id, "call-1");
        expect(handed.heard, "Fix the build.");

        unawaited(held.close());
        async.flushMicrotasks();
      });
    });

    test("written down around it", () {
      fakeAsync((async) {
        final (held, events) = opened(async);
        sockets.last.receive(heard("Fix the "));
        sockets.last.receive(call);
        async.flushMicrotasks();
        expect(events, isEmpty);

        sockets.last.receive(heard("build."));
        async.elapse(const Duration(milliseconds: 500));
        final handed = events.single as HandedOff;
        expect(handed.id, "call-1");
        expect(handed.heard, "Fix the build.");

        unawaited(held.close());
        async.flushMicrotasks();
      });
    });

    test("whatever the voice said beside it", () {
      fakeAsync((async) {
        final (held, events) = opened(async);
        sockets.last.receive(call);
        async.flushMicrotasks();
        expect(events, isEmpty);

        sockets.last
          ..receive(heard("Fix the build."))
          ..receive(
            turn({
              "outputTranscription": {"text": "Sure."},
              "turnComplete": true,
            }),
          );
        async.elapse(const Duration(milliseconds: 500));
        final handed = events.single as HandedOff;
        expect(handed.id, "call-1");
        expect(handed.heard, "Fix the build.");

        unawaited(held.close());
        async.flushMicrotasks();
      });
    });

    test("a call that follows has no words to wait for", () {
      fakeAsync((async) {
        final (held, events) = opened(async);
        sockets.last
          ..receive(heard("No, open a pull request."))
          ..receive({
            "toolCall": {
              "functionCalls": [
                {
                  "id": "call-2",
                  "name": AnswerTool.name,
                  "args": {"prompt": 3.0, "answer": "deny"},
                },
              ],
            },
          });
        async.elapse(const Duration(milliseconds: 500));
        final answered = events.single as PromptAnswered;
        expect((answered.prompt, answered.answer), (3, "deny"));
        expect(answered.heard, "No, open a pull request.");

        held.report("Denied.", to: answered);
        final response = sockets.last.sent.last["toolResponse"] as Map;
        expect(
          (response["functionResponses"] as List).single["name"],
          AnswerTool.name,
        );

        sockets.last.receive(call);
        async.elapse(const Duration(milliseconds: 500));
        expect((events.last as HandedOff).heard, isEmpty);

        unawaited(held.close());
        async.flushMicrotasks();
      });
    });

    test("or with none where they never come", () {
      fakeAsync((async) {
        final (held, events) = opened(async);
        sockets.last.receive(call);
        async.elapse(const Duration(seconds: 5));
        expect((events.single as HandedOff).heard, isEmpty);

        unawaited(held.close());
        async.flushMicrotasks();
      });
    });
  });

  test("a socket that drops with no way back ends the conversation", () async {
    await sockets.last.drop("Quota exceeded.");
    await pumpEventQueue();

    expect("${(events.single as LiveEnded).error}", "Quota exceeded.");
    expect(sockets, hasLength(1));
  });

  test("and one that says nothing of why still says it dropped", () async {
    await sockets.last.drop("");
    await pumpEventQueue();

    expect("${(events.single as LiveEnded).error}", "The call dropped.");
  });

  test("closing lets the devices and the socket go, and ends it", () async {
    await session.close();
    await pumpEventQueue();

    expect(audio.closed, isTrue);
    expect(sockets.last.closed, isTrue);
    expect((events.single as LiveEnded).error, isNull);
  });
}
