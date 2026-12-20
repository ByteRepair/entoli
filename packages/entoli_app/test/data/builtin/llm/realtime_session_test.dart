import "dart:convert";

import "package:entoli_core/agent/llm/openai_client.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../../fakes.dart";

void main() {
  late FakeLiveCall call;
  late LiveSession session;
  late List<LiveEvent> events;
  late http.MultipartRequest request;

  /// A session opened against a service that answers the call.
  Future<void> open({int status = 201}) async {
    final devices = FakeLiveDevices();
    session =
        OpenAiClient(
          baseUrl: Uri.parse("https://example.test/v1"),
          apiKey: "sk-test",
          httpClient: MockClient.streaming((sent, _) async {
            request = sent as http.MultipartRequest;
            return http.StreamedResponse(
              Stream.value(utf8.encode("answer")),
              status,
            );
          }),
        ).converse(
          devices,
          model: "gpt-realtime",
          transcriber: "gpt-transcribe",
          voice: "marin",
        );
    call = devices.calls.single;
    events = [];
    session.events.listen(events.add);
    await session.open(const LiveBrief("Be brief."));
  }

  tearDown(() => session.close());

  List<Map<String, dynamic>> sent() => [
    for (final message in call.sent)
      jsonDecode(message) as Map<String, dynamic>,
  ];

  /// The user said [words], as the service reports an utterance.
  void hear(String item, String words) {
    call.receive({
      "type": "input_audio_buffer.speech_started",
      "item_id": item,
    });
    call.receive({"type": "input_audio_buffer.committed", "item_id": item});
    call.receive({
      "type": "conversation.item.input_audio_transcription.completed",
      "item_id": item,
      "transcript": words,
    });
  }

  void reply(List<Map<String, dynamic>> output, {String status = "completed"}) {
    call.receive({"type": "response.created"});
    call.receive({
      "type": "response.done",
      "response": {"status": status, "output": output},
    });
  }

  Map<String, dynamic> spoken(String words) => {
    "type": "message",
    "content": [
      {"type": "output_audio", "transcript": words},
    ],
  };

  const handOff = {
    "type": "function_call",
    "name": "hand_off",
    "call_id": "call_1",
    "arguments": "{}",
  };

  test("the call is this end's offer and the session's settings", () async {
    await open();

    expect(request.url.path, "/v1/realtime/calls");
    expect(request.headers["authorization"], "Bearer sk-test");
    expect(request.fields["sdp"], "offer over oai-events");
    final settings = jsonDecode(request.fields["session"]!) as Map;
    expect(settings["model"], "gpt-realtime");
    expect(settings["instructions"], "Be brief.");
    expect(settings["audio"]["output"]["voice"], "marin");
    expect(
      [for (final tool in settings["tools"] as List) tool["name"]],
      ["hand_off", "answer_prompt", "remain_silent"],
    );
    expect(call.answer, "answer");
  });

  test("an answer is reported with the words it answered", () async {
    await open();
    hear("item_1", "how are you");
    reply([spoken("Well, thanks.")]);
    await pumpEventQueue();

    final answered = events.whereType<Answered>().single;
    expect(answered.heard, "how are you");
    expect(answered.said, "Well, thanks.");
  });

  test("an answer waits for the words still being transcribed", () async {
    await open();
    call.receive({"type": "input_audio_buffer.committed", "item_id": "item_1"});
    reply([spoken("Well, thanks.")]);
    await pumpEventQueue();
    expect(events.whereType<Answered>(), isEmpty);

    call.receive({
      "type": "conversation.item.input_audio_transcription.completed",
      "item_id": "item_1",
      "transcript": "how are you",
    });
    await pumpEventQueue();
    expect(events.whereType<Answered>().single.heard, "how are you");
  });

  test("a hand-off waiting for its words outlives the next answer", () async {
    await open();
    call.receive({"type": "input_audio_buffer.committed", "item_id": "item_1"});
    reply([handOff]);
    hear("item_2", "and thanks");
    reply([spoken("You are welcome.")]);
    await pumpEventQueue();
    expect(events, isEmpty);

    call.receive({
      "type": "conversation.item.input_audio_transcription.completed",
      "item_id": "item_1",
      "transcript": "what is the weather",
    });
    await pumpEventQueue();
    expect(events.map((e) => e.runtimeType), [HandedOff, Answered]);
    expect((events.first as HandedOff).heard, "what is the weather");
    expect((events.last as Answered).heard, "and thanks");
  });

  test("what the service says after the end is not reported", () async {
    await open();
    call.receive({
      "type": "response.done",
      "response": {
        "status": "failed",
        "status_details": {
          "error": {"message": "You are out of credit."},
        },
      },
    });
    call.receive({"type": "output_audio_buffer.started"});
    await pumpEventQueue();

    expect(events.map((e) => e.runtimeType), [LiveEnded]);
  });

  test("an answer stops waiting for words that never come", () {
    fakeAsync((async) {
      open();
      async.flushMicrotasks();
      call.receive({
        "type": "input_audio_buffer.committed",
        "item_id": "item_1",
      });
      reply([spoken("Well, thanks.")]);
      async.elapse(const Duration(seconds: 4));
      expect(events.whereType<Answered>(), isEmpty);

      async.elapse(const Duration(seconds: 1));
      expect(events.whereType<Answered>().single.heard, isEmpty);
    });
  });

  test("a refused ask to speak does not hold the next one back", () async {
    await open();
    session.report("The agent finished.");
    call.receive({
      "type": "error",
      "error": {"code": "invalid_request_error"},
    });
    await pumpEventQueue();

    session.report("The agent finished again.");
    expect(sent().map((event) => event["type"]), [
      "conversation.item.create",
      "response.create",
      "conversation.item.create",
      "response.create",
    ]);
  });

  test("a hand-off carries the user's own words", () async {
    await open();
    hear("item_1", "what is the weather in Athens");
    reply([handOff]);
    await pumpEventQueue();

    final handed = events.whereType<HandedOff>().single;
    expect(handed.id, "call_1");
    expect(handed.heard, "what is the weather in Athens");
  });

  test("an answer to a prompt names it, the hand-off after it going "
      "without words", () async {
    await open();
    hear("item_1", "no, open a pull request");
    reply([
      {
        "type": "function_call",
        "name": "answer_prompt",
        "call_id": "call_2",
        "arguments": '{"prompt": 3, "answer": "deny"}',
      },
      handOff,
    ]);
    await pumpEventQueue();

    final answered = events.first as PromptAnswered;
    expect(
      (answered.id, answered.prompt, answered.answer),
      ("call_2", 3, "deny"),
    );
    expect(answered.heard, "no, open a pull request");
    expect((events.last as HandedOff).heard, isEmpty);
  });

  test("a reply cut short answers nothing, and its words wait", () async {
    await open();
    hear("item_1", "tell me about");
    reply([spoken("Sure, it")], status: "cancelled");
    hear("item_2", "the weather");
    reply([handOff]);
    await pumpEventQueue();

    expect(events.whereType<Answered>(), isEmpty);
    expect(
      events.whereType<HandedOff>().single.heard,
      "tell me about the weather",
    );
  });

  test(
    "a hand-off is answered by its id, and the voice asked to say it",
    () async {
      await open();
      session.report(
        "Sunny, 24 degrees.",
        to: const HandedOff("call_1", heard: ""),
      );

      expect(sent(), [
        {
          "type": "conversation.item.create",
          "item": {
            "type": "function_call_output",
            "call_id": "call_1",
            "output": "Sunny, 24 degrees.",
          },
        },
        {"type": "response.create"},
      ]);
    },
  );

  test("silence is answered without asking for another reply", () async {
    await open();
    hear("item_1", "just thinking aloud");
    reply([
      {"type": "function_call", "name": "remain_silent", "call_id": "call_2"},
    ]);
    hear("item_2", "how is it going");
    reply([spoken("Nearly there.")]);
    await pumpEventQueue();

    expect(sent(), [
      {
        "type": "conversation.item.create",
        "item": {
          "type": "function_call_output",
          "call_id": "call_2",
          "output": SilenceTool.result,
        },
      },
    ]);
    // What was met with silence is not the next answer's question.
    expect(events.whereType<Answered>().map((e) => (e.heard, e.said)), [
      ("just thinking aloud", ""),
      ("how is it going", "Nearly there."),
    ]);
  });

  test("a report made during a reply is spoken after it", () async {
    await open();
    call.receive({"type": "response.created"});
    await pumpEventQueue();
    session.report("The agent finished.");
    await pumpEventQueue();
    expect(sent().map((event) => event["type"]), ["conversation.item.create"]);

    call.receive({
      "type": "response.done",
      "response": {"status": "completed", "output": <Object>[]},
    });
    await pumpEventQueue();
    expect(sent().last, {"type": "response.create"});
  });

  test("a reply that failed ends the conversation with why", () async {
    await open();
    call.receive({"type": "response.created"});
    call.receive({
      "type": "response.done",
      "response": {
        "status": "failed",
        "status_details": {
          "error": {"message": "You are out of credit."},
        },
      },
    });
    await pumpEventQueue();

    expect(
      "${events.whereType<LiveEnded>().single.error}",
      "You are out of credit.",
    );
  });
}
