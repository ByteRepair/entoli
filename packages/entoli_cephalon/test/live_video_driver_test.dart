import "dart:async";
import "dart:convert";

import "package:entoli_cephalon/src/drivers/live_video_driver.dart";
import "package:entoli_cephalon/src/drivers/reports.dart" show nothingToHandOff;
import "package:entoli_cephalon/src/executor.dart";
import "package:entoli_cephalon/src/prompt.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

void main() {
  late FakeHost host;
  late FakeLiveAudio audio;
  late List<FakeSocket> sockets;
  late LiveVideoDriver driver;
  late List<LiveEvent> events;
  late List<Object> errors;
  late ApproveMode mode;
  late CephalonApproval approve;

  Future<FakeSocket> dial(Uri _, {List<String>? protocols}) async {
    final socket = FakeSocket();
    sockets.add(socket);
    scheduleMicrotask(() => socket.receive({"setupComplete": {}}));
    return socket;
  }

  void build() {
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
        approve: (request) => approve(request),
        approveMode: () => mode,
        pause: (_) async {},
      ),
      vision: host,
    );
    events = [];
    errors = [];
    driver.events.listen(events.add, onError: errors.add);
  }

  setUp(() async {
    mode = ApproveMode.never;
    approve = (_) async => true;
    build();
    await driver.open("Mind the user's mail.");
  });

  tearDown(() => driver.close());

  Map<String, dynamic> call(String id, String tool, [String? commands]) => {
    "toolCall": {
      "functionCalls": [
        {
          "id": id,
          "name": tool,
          if (commands != null) "args": {"commands": commands},
        },
      ],
    },
  };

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
      {
        "name": AnswerTool.name,
        "description": AnswerTool.description,
        "parameters": AnswerTool.schema,
      },
    ]);
    expect(setup["outputAudioTranscription"], isEmpty);
    expect(audio.speaker, isFalse);
    expect(host.framesAsked, (maxWidth: 1024, fps: 1.0));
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
    sockets.last.receive(
      call("d1", DesktopTool.name, "move 400,200\nclick\nsay Done that"),
    );
    await pumpEventQueue();

    expect(host.acts, ["left click x1 at 200.0,100.0"]);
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
    sockets.last.receive(call("d1", DesktopTool.name, "click"));
    await pumpEventQueue();

    expect(host.acts, isEmpty);
    expect(jsonEncode(sent().last), contains(LiveVideoDriver.noPicture));
  });

  // The call waits a moment for its words to be written down.
  test("a hand-off carries what was typed, and one with nothing new hands "
      "off nothing", () {
    fakeAsync((async) {
      build();
      unawaited(driver.open(""));
      async.flushMicrotasks();
      driver.tell("Open the report");
      sockets.last.receive(call("h1", HandOffTool.name));
      async.elapse(const Duration(seconds: 1));
      final handed = events.whereType<HandedOff>().single;
      expect(handed.heard, "Open the report");
      driver.report("Started.", to: handed);
      expect(jsonEncode(sent().last), contains("Started."));

      driver.report("The agent opened it");
      sockets.last.receive(call("h2", HandOffTool.name));
      async.elapse(const Duration(seconds: 1));
      expect(jsonEncode(sent().last), contains(nothingToHandOff));
      expect(events.whereType<HandedOff>(), hasLength(1));

      unawaited(driver.close());
      async.flushMicrotasks();
    });
  });

  // The model may hear nothing while a call of it is open.
  test("a call that waits on the user answers with the prompt, and what came "
      "of it follows their words", () {
    fakeAsync((async) {
      build();
      mode = ApproveMode.ask;
      final allowed = Completer<bool>();
      approve = (_) {
        driver.ask("Prompt 1: may it click?");
        return allowed.future;
      };
      unawaited(driver.open(""));
      async.flushMicrotasks();
      host.frameFeed.add(pictureOf());
      driver.tell("Click it");
      sockets.last.receive(call("d1", DesktopTool.name, "move 10,10\nclick"));
      async.flushMicrotasks();
      expect(jsonEncode(sent().last), contains("Prompt 1"));

      sockets.last.receive(call("d2", DesktopTool.name, "click"));
      async.flushMicrotasks();
      expect(jsonEncode(sent().last), contains(LiveVideoDriver.unfinished));

      // What was typed before it was asked is no answer to it.
      void answers(String id) {
        sockets.last.receive({
          "toolCall": {
            "functionCalls": [
              {
                "id": id,
                "name": AnswerTool.name,
                "args": {"prompt": 1, "answer": "allow"},
              },
            ],
          },
        });
        async.elapse(const Duration(seconds: 6));
      }

      answers("a1");
      expect(events.whereType<PromptAnswered>().last.heard, isEmpty);
      sockets.last.receive({
        "serverContent": {
          "inputTranscription": {"text": "Yes"},
        },
      });
      answers("a2");
      expect(events.whereType<PromptAnswered>().last.heard, "Yes");

      allowed.complete(true);
      async.flushMicrotasks();
      expect(host.acts, ["left click x1 at 5.0,5.0"]);
      expect(jsonEncode(sent().last), contains("#2 click -> sent"));

      unawaited(driver.close());
      async.flushMicrotasks();
    });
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
    await driver.hush();
    await pumpEventQueue();

    expect(host.acts, ["release all"]);
    final answers = sent().where((m) => m.containsKey("toolResponse"));
    expect(answers, hasLength(2));
    expect(
      answers.map(jsonEncode),
      everyElement(contains(LiveVideoDriver.stopped)),
    );
  });

  test("what it heard, did and said is one answer, once its turn is "
      "complete", () async {
    host.frameFeed.add(pictureOf());
    await pumpEventQueue();
    sockets.last.receive({
      "serverContent": {
        "inputTranscription": {"text": "Click it"},
      },
    });
    expect(driver.asking, "Click it");
    sockets.last
      ..receive(call("d1", DesktopTool.name, "move 10,10"))
      ..receive({
        "serverContent": {
          "outputTranscription": {"text": "Done."},
          "turnComplete": true,
        },
      });
    await pumpEventQueue();

    final answer = events.whereType<Answered>().single;
    expect(answer.heard, "Click it");
    expect(answer.said, "Done.\n\n- `move 10,10`: done");
    expect((events.last as Working).working, isFalse);
    expect(driver.asking, isEmpty);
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
      sockets.last.receive(call("d1", DesktopTool.name, "move 400,200\nclick"));
      await pumpEventQueue();

      expect(errors.single, isA<DesktopFailure>());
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

    expect(events.whereType<LiveEnded>(), hasLength(1));
    expect(audio.closed, isTrue);
    expect(sockets.last.closed, isTrue);
    expect(host.log, contains("release all"));
    expect(host.log, isNot(contains("ghost hide")), reason: "the app's to do");
  });
}
