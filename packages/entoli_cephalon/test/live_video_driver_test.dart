import "dart:async";
import "dart:convert";

import "package:entoli_cephalon/src/drivers/live_video_driver.dart";
import "package:entoli_cephalon/src/drivers/events.dart" show nothingToHandOff;
import "package:entoli_cephalon/src/executor.dart";
import "package:entoli_cephalon/src/prompt.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/live_voice.dart" show HandOffTool;
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

void main() {
  late FakeHost host;
  late FakeLiveAudio audio;
  late List<FakeSocket> sockets;
  late LiveVideoDriver driver;
  late List<CephalonEvent> events;

  Future<FakeSocket> dial(Uri _, {List<String>? protocols}) async {
    final socket = FakeSocket();
    sockets.add(socket);
    scheduleMicrotask(() => socket.receive({"setupComplete": {}}));
    return socket;
  }

  setUp(() async {
    host = FakeHost();
    audio = FakeLiveAudio();
    sockets = [];
    driver = LiveVideoDriver(
      link: LiveVideoLink(
        model: "gemini-live",
        endpoint: Uri.parse("wss://example.test/live?key=k"),
        devices: FakeLiveDevices(audio, dial),
      ),
      executor: CephalonExecutor(
        host,
        approve: (_) async => true,
        approveMode: () => ApproveMode.never,
        pause: (_) async {},
      ),
      vision: host,
    );
    events = [];
    driver.events.listen(events.add);
    await driver.open("Mind the user's mail.");
  });

  tearDown(() => driver.close());

  /// Everything sent since the setup.
  List<Map<String, dynamic>> sent() => sockets.last.sent.skip(1).toList();

  test("the call is set up to watch, with the desktop and hand-off "
      "tools", () {
    final setup = sockets.single.sent.first["setup"] as Map;
    expect(setup["model"], "models/gemini-live");
    expect(setup["generationConfig"], {
      "responseModalities": ["AUDIO"],
    });
    final instructions =
        ((setup["systemInstruction"] as Map)["parts"] as List).single as Map;
    expect(instructions["text"], startsWith("You are the user's assistant"));
    expect(instructions["text"], endsWith("Mind the user's mail."));
    expect(((setup["tools"] as List).single as Map)["functionDeclarations"], [
      {
        "name": DesktopTool.name,
        "description": DesktopTool.description,
        "parameters": DesktopTool.schema,
      },
      {"name": HandOffTool.name, "description": HandOffTool.description},
    ]);
    expect(setup["outputAudioTranscription"], isEmpty);
    expect(audio.speaker, isFalse);
    expect(host.framesAsked, (maxWidth: 1024, fps: 1.0));
    expect(driver.hears, isTrue);
  });

  test("each frame goes up as a JPEG", () async {
    host.frameFeed.add(pictureOf(display, 7));
    await pumpEventQueue();

    expect(sent().single, {
      "realtimeInput": {
        "video": {
          "data": base64Encode([7]),
          "mimeType": "image/jpeg",
        },
      },
    });
  });

  test("a desktop call runs on the newest frame and is answered with what "
      "came of it", () async {
    host.frameFeed.add(pictureOf());
    await pumpEventQueue();
    sockets.last.receive({
      "toolCall": {
        "functionCalls": [
          {
            "id": "d1",
            "name": DesktopTool.name,
            "args": {"commands": "move 400,200\nclick\nsay Done that"},
          },
        ],
      },
    });
    await pumpEventQueue();

    expect(host.acts, ["left click x1 at 200.0,100.0"]);
    expect(events.map((e) => e.runtimeType), [
      CephalonActed,
      CephalonActed,
      CephalonSaid,
    ]);
    final response =
        ((sent().last["toolResponse"] as Map)["functionResponses"] as List)
                .single
            as Map;
    expect(response["id"], "d1");
    expect(response["name"], DesktopTool.name);
    final result = (response["response"] as Map)["result"] as String;
    expect(result, contains("#1 move 400,200 -> done"));
    expect(result, contains("#2 click -> sent via targeted"));
    expect(result, contains("Cursor: 400,200"));
  });

  test("a desktop call before any frame does nothing and says so", () async {
    sockets.last.receive({
      "toolCall": {
        "functionCalls": [
          {
            "id": "d1",
            "name": DesktopTool.name,
            "args": {"commands": "click"},
          },
        ],
      },
    });
    await pumpEventQueue();

    expect(host.acts, isEmpty);
    expect(jsonEncode(sent().last), contains(LiveVideoDriver.noPicture));
  });

  test("a hand-off is answered at once and carries what was heard", () async {
    sockets.last
      ..receive({
        "serverContent": {
          "inputTranscription": {"text": "Find the report"},
        },
      })
      ..receive({
        "toolCall": {
          "functionCalls": [
            {"id": "h1", "name": HandOffTool.name},
          ],
        },
      });
    await pumpEventQueue();

    expect((events.single as CephalonHandedOff).words, "Find the report");
    expect(jsonEncode(sent().last), contains(LiveVideoDriver.handedOff));
  });

  test("a second hand-off with nothing new from the user hands off "
      "nothing", () async {
    Map<String, dynamic> handOff(String id) => {
      "toolCall": {
        "functionCalls": [
          {"id": id, "name": HandOffTool.name},
        ],
      },
    };
    driver.tell("Open the report");
    sockets.last.receive(handOff("h1"));
    driver.report("The agent opened it");
    sockets.last.receive(handOff("h2"));
    await pumpEventQueue();

    expect((events.single as CephalonHandedOff).words, "Open the report");
    expect(jsonEncode(sent().last), contains(nothingToHandOff));
  });

  test("stop drops desktop calls still queued", () async {
    host.frameFeed.add(pictureOf());
    await pumpEventQueue();
    sockets.last.receive({
      "toolCall": {
        "functionCalls": [
          for (final id in ["d1", "d2"])
            {
              "id": id,
              "name": DesktopTool.name,
              "args": {"commands": "move 10,10\nclick"},
            },
        ],
      },
    });
    await driver.stop();
    await pumpEventQueue();

    expect(host.acts, ["release all"]);
    final answers = sent().where((m) => m.containsKey("toolResponse"));
    expect(answers, hasLength(2));
    expect(
      answers.map(jsonEncode),
      everyElement(contains(LiveVideoDriver.stopped)),
    );
  });

  test("what the model says is reported once its turn is complete", () async {
    sockets.last
      ..receive({
        "serverContent": {
          "outputTranscription": {"text": "On "},
        },
      })
      ..receive({
        "serverContent": {
          "outputTranscription": {"text": "it."},
          "turnComplete": true,
        },
      });
    await pumpEventQueue();

    expect((events.first as CephalonSaid).text, "On it.");
    expect(events.last, isA<CephalonIdle>());
  });

  test("what the user says is reported once, ahead of what it led "
      "to", () async {
    host.frameFeed.add(pictureOf());
    await pumpEventQueue();
    sockets.last
      ..receive({
        "serverContent": {
          "inputTranscription": {"text": "Click it"},
        },
      })
      ..receive({
        "toolCall": {
          "functionCalls": [
            {
              "id": "d1",
              "name": DesktopTool.name,
              "args": {"commands": "move 10,10"},
            },
          ],
        },
      })
      ..receive({
        "serverContent": {
          "outputTranscription": {"text": "Done."},
          "turnComplete": true,
        },
      });
    await pumpEventQueue();

    expect((events.first as CephalonHeard).text, "Click it");
    expect(events.whereType<CephalonHeard>(), hasLength(1));
    expect(events.whereType<CephalonActed>(), hasLength(1));
    expect(events.last, isA<CephalonIdle>());
  });

  for (final (how, end) in [
    ("fails", () => host.frameFeed.addError(const DesktopFailure("capture"))),
    ("ends", () => unawaited(host.frameFeed.close())),
  ]) {
    test("nothing more is done once the picture feed $how", () async {
      host.frameFeed.add(pictureOf());
      await pumpEventQueue();
      end();
      await pumpEventQueue();
      sockets.last.receive({
        "toolCall": {
          "functionCalls": [
            {
              "id": "d1",
              "name": DesktopTool.name,
              "args": {"commands": "move 400,200\nclick"},
            },
          ],
        },
      });
      await pumpEventQueue();

      expect((events.single as CephalonEnded).error, isNotNull);
      expect(host.acts, ["release all"]);
    });
  }

  test("tell and the microphone reach the call", () async {
    driver.tell("Open the browser");
    driver.setMicrophone(true);
    expect(audio.microphone, isTrue);
    audio.hear([1, 2]);
    await pumpEventQueue();
    driver.setMicrophone(false);

    expect(audio.microphone, isFalse);
    expect(sent(), [
      {
        "realtimeInput": {"text": "Open the browser"},
      },
      {
        "realtimeInput": {
          "audio": {
            "data": base64Encode([1, 2]),
            "mimeType": "audio/pcm;rate=16000",
          },
        },
      },
      {
        "realtimeInput": {"audioStreamEnd": true},
      },
    ]);
  });

  test("close ends the events once, and lets go", () async {
    await driver.close();
    await driver.close();
    await pumpEventQueue();

    expect(events.whereType<CephalonEnded>(), hasLength(1));
    expect(audio.closed, isTrue);
    expect(sockets.last.closed, isTrue);
    expect(host.log, contains("release all"));
    expect(host.log, isNot(contains("ghost hide")), reason: "the app's to do");
  });
}
