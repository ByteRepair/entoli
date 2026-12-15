import "dart:convert";

import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/live_tools.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;

import "../../../fakes.dart";
import "../../../live_service.dart";

void main() {
  late LiveService service;
  late LiveVoice voice;
  late LiveSession session;
  late List<LiveEvent> events;

  SpeechToSpeechModel model() =>
      const OpenAiProvider().resolve<SpeechToSpeechModel>(
        "gpt-realtime",
        ModelHost(
          client: () => OpenAiClient(
            baseUrl: Uri.parse("https://api.openai.com/v1"),
            apiKey: "sk-test",
            httpClient: service.client,
          ),
        ),
      )!;

  setUp(() {
    final calls = FakeLiveVoice();
    voice = calls;
    service = LiveService(calls);
  });

  Future<void> open() async {
    session = model().converse(voice.call(), voice: "marin");
    await session.open("Be brief.");
    events = [];
    session.events.listen(events.add);
  }

  test("the call is made with the offer and the whole session", () async {
    await open();

    final made = service.made!;
    expect(made.url.toString(), "https://api.openai.com/v1/realtime/calls");
    expect(made.headers["authorization"], "Bearer sk-test");
    expect(made.body, contains("offer for oai-events"));
    final settings =
        jsonDecode(RegExp(r"^\{.*\}$", multiLine: true).stringMatch(made.body)!)
            as Map<String, dynamic>;
    expect(settings["model"], "gpt-realtime");
    expect(settings["instructions"], "Be brief.");
    expect(settings["audio"]["output"], {"voice": "marin"});
    expect(
      settings["audio"]["input"]["turn_detection"],
      containsPair("interrupt_response", true),
    );
    expect(settings["audio"]["input"]["transcription"], isNotEmpty);
    expect(
      [for (final tool in settings["tools"] as List) tool["name"]],
      [handOffName, staySilentName],
    );
    expect(service.call.answer, "answer");
  });

  test("a refused call says why", () async {
    service.answer = () =>
        http.Response('{"error": {"message": "No such model."}}', 404);
    await expectLater(
      open(),
      throwsA(
        isA<LlmException>().having((e) => "$e", "why", contains("No such")),
      ),
    );
  });

  test("a caption grows by its deltas and is finished whole", () async {
    await open();
    final said = service.userStarts();
    for (final delta in ["List ", "the files"]) {
      service.say("conversation.item.input_audio_transcription.delta", {
        "item_id": said,
        "delta": delta,
      });
    }
    service.heard(said, "List the files.");
    await pumpEventQueue();

    expect((events.first as UserSpoke).captionId, said);
    expect(
      [
        for (final e in events.whereType<CaptionHeard>())
          (e.id, e.speaker, e.text, e.finished),
      ],
      [
        (said, LiveSpeaker.user, "List ", false),
        (said, LiveSpeaker.user, "List the files", false),
        (said, LiveSpeaker.user, "List the files.", true),
      ],
    );
  });

  test("a hand-off is asked once its call is whole", () async {
    await open();
    service.say("response.output_item.done", {
      "item": {
        "type": "function_call",
        "status": "incomplete",
        "call_id": "cut",
        "name": handOffName,
        "arguments": '{"request": "List the',
      },
    });
    final id = service.handsOff("List the files");
    await pumpEventQueue();

    final asked = events.whereType<HandOffAsked>().single;
    expect((asked.id, asked.request), (id, "List the files"));

    session.completeHandOff(id, "Two files.");
    expect(service.results, {id: "Two files."});
  });

  test("staying silent is answered without asking for a reply", () async {
    await open();
    final id = service.calls(staySilentName, const {});
    await pumpEventQueue();

    expect(service.results, {id: "Nothing said."});
    expect(service.asked, 0);
    expect(events, isEmpty);
  });

  test("an empty hand-off is sent back once, and not again", () async {
    await open();
    service.handsOff(" ");
    await pumpEventQueue();
    expect(service.asked, 1);
    service.handsOff(" ");
    await pumpEventQueue();
    expect(service.asked, 1);
    expect(events.whereType<HandOffAsked>(), isEmpty);
  });

  group("a reply asked for", () {
    test(
      "waits for the one under way, and asks made meanwhile are one",
      () async {
        await open();
        service.replyStarts();
        await pumpEventQueue();
        session
          ..askReply()
          ..askReply();
        expect(service.asked, 0);

        service.replyEnds();
        await pumpEventQueue();
        expect(service.asked, 1);
      },
    );

    test("waits for the user to finish and be answered", () async {
      await open();
      service.userStarts();
      await pumpEventQueue();
      session.askReply();
      expect(service.asked, 0);

      service.replies("Yes?");
      await pumpEventQueue();
      expect(service.asked, 1);
    });

    test("is asked again where the server's own got in first", () async {
      await open();
      session.askReply();
      service
        ..say("response.created")
        ..say("error", {
          "error": {"code": "busy", "event_id": service.told.last["event_id"]},
        });
      await pumpEventQueue();
      expect(service.asked, 1);

      service.replyEnds();
      await pumpEventQueue();
      expect(service.asked, 2);
    });
  });

  test("cutting a reply stops the making and the playing of it", () async {
    await open();
    session.cutReply();
    expect(service.told, isEmpty);

    service.replyStarts();
    await pumpEventQueue();
    session.cutReply();
    expect(
      [for (final event in service.told) event["type"]],
      ["response.cancel", "output_audio_buffer.clear"],
    );
  });

  test(
    "a reply the service could not make is told, and the session goes on",
    () async {
      await open();
      service
        ..say("response.created")
        ..say("response.done", {
          "response": {
            "status": "failed",
            "status_details": {
              "error": {
                "code": "insufficient_quota",
                "message": "Out of quota.",
              },
            },
          },
        })
        ..replyStarts();
      await pumpEventQueue();

      expect((events.first as ReplyFailed).error, "Out of quota.");
      expect(events.last, isA<ReplyStarted>());
    },
  );

  test("the far side hanging up ends the session", () async {
    await open();
    await service.call.drop();
    await pumpEventQueue();
    expect(events.single, isA<LiveEnded>());
  });
}
