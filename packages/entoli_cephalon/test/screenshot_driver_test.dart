import "dart:async";

import "package:entoli_cephalon/src/drivers/picture_history.dart";
import "package:entoli_cephalon/src/drivers/screenshot_driver.dart";
import "package:entoli_cephalon/src/drivers/reports.dart" show nothingToHandOff;
import "package:entoli_cephalon/src/executor.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/l10n/translation.dart" show Verbatim;
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/room/chat_room.dart" show RetryPolicy;
import "package:entoli_core/model/voice.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

/// A model that answers call [at] with what [reply] scripts, streamed.
class FakeLlmClient implements LlmClient {
  FakeLlmClient(this.reply);

  final List<LlmChunk> Function(int at) reply;
  final sent = <List<LlmMessage>>[];
  final tools = <List<LlmTool>>[];

  /// Calls that send nothing until they are cancelled.
  final silent = <int>{};
  var cancelled = 0;

  /// Calls that fail once their reply is out, and with what.
  final failing = <int, LlmException>{};

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) {
    final at = sent.length;
    sent.add(List.of(messages));
    this.tools.add(tools);
    if (silent.contains(at)) {
      return StreamController<LlmChunk>(onCancel: () => cancelled++).stream;
    }
    return _replied(at);
  }

  Stream<LlmChunk> _replied(int at) async* {
    yield* Stream.fromIterable(reply(at));
    if (failing[at] case final error?) throw error;
  }

  @override
  void close() {}
}

/// A reply of [lines], streamed in two pieces split mid-line.
List<LlmChunk> said(String lines, {List<LlmToolCall> calls = const []}) {
  final half = lines.length ~/ 2;
  return [
    LlmTextChunk(lines.substring(0, half)),
    LlmTextChunk(lines.substring(half)),
    LlmCompletion(
      message: LlmMessage(
        role: LlmRole.assistant,
        text: lines,
        toolCalls: calls,
      ),
      stop: calls.isEmpty ? LlmStop.answered : LlmStop.toolUse,
    ),
  ];
}

/// A microphone whose words are [heard]'s.
class FakeEars implements ListeningSession {
  final heard = StreamController<VoiceEvent>();
  var listening = false;
  var disposed = false;

  @override
  Stream<VoiceEvent> get events => heard.stream;

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  Future<void> setListening(bool on, {bool finish = false}) async =>
      listening = on;

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late FakeHost host;
  late FakeLlmClient client;
  late ScreenshotDriver driver;
  late List<LiveEvent> events;
  late List<Object> errors;
  late bool done;
  late Future<ListeningSession> Function() listen;
  late RetryPolicy retry;

  void build(List<LlmChunk> Function(int at) reply, {int maxSteps = 50}) {
    client = FakeLlmClient(reply);
    driver = ScreenshotDriver(
      client: client,
      model: "vision",
      vision: host,
      retry: () => retry,
      listen: () => listen(),
      gaveUp: (steps) => "Gave up after $steps.",
      maxSteps: maxSteps,
      executor: CephalonExecutor(
        host,
        approve: (_) async => true,
        approveMode: () => ApproveMode.never,
        pause: (_) async {},
      ),
    );
    events = [];
    errors = [];
    done = false;
    driver.events.listen(
      events.add,
      onError: errors.add,
      onDone: () => done = true,
    );
  }

  /// How many times it came to rest, its task done.
  int rests() => events.where((e) => e is Working && !e.working).length;
  List<Answered> answers() => events.whereType<Answered>().toList();
  List<HandedOff> handOffs() => events.whereType<HandedOff>().toList();

  /// Lets the driver run until [done], or gives up.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await pumpEventQueue();
    }
  }

  /// Opens it and asks for [ask], until it rests.
  Future<void> finishes(String ask) async {
    await driver.open("");
    driver.tell(ask);
    await until(() => rests() > 0);
  }

  setUp(() {
    host = FakeHost();
    listen = () async => FakeEars();
    retry = RetryPolicy(rounds: 2, wait: (_, _) async {});
  });

  test("commands run as their lines complete, until the model "
      "finishes", () async {
    build((_) => said("move 400,200\nclick\nsay Clicking it\nfinish Done."));
    await driver.open("Be careful.");
    driver.tell("Click the button");
    await until(() => rests() > 0);

    expect(host.acts, ["left click x1 at 200.0,100.0", "release all"]);
    final answer = answers().single;
    expect(answer.heard, "Click the button");
    expect(answer.said, startsWith("Clicking it\n\nDone.\n\n- `move 400,200`"));
    expect(client.sent, hasLength(1));

    final [system, user] = client.sent.single;
    expect(system.role, LlmRole.system);
    expect(system.text, endsWith("Be careful."));
    expect(user.text, startsWith("Click the button"));
    expect(user.text, contains("Status:\nDate: "));
    expect(user.attachments.single.mimeType, "image/jpeg");
    expect(client.tools.single.single.name, HandOffTool.name);
  });

  test("each step sends a new picture with what came of the last", () async {
    build((at) => said(at == 0 ? "move 10,10" : "finish ok"));
    await finishes("Go");

    expect(client.sent, hasLength(2));
    final last = client.sent.last.last;
    expect(last.text, contains("#1 move 10,10 -> done"));
    expect(last.attachments.single.bytes, [2]);
  });

  test("a model that never finishes is stopped at the step limit", () async {
    build((_) => said("sleep 1"), maxSteps: 3);
    await driver.open("");
    driver.tell("Go");
    await until(() => host.log.contains("release all"));
    await pumpEventQueue();

    expect(client.sent, hasLength(3));
    expect(answers().single.said, startsWith("Gave up after 3."));
  });

  const handOff = LlmToolCall(
    id: "c1",
    name: HandOffTool.name,
    argumentsJson: "{}",
  );

  test("a hand-off waits for the next tell before going on", () async {
    build(
      (at) => at == 0 ? said("", calls: [handOff]) : said("finish Opened it."),
    );
    await driver.open("");
    driver.tell("Find my notes file");
    await until(() => handOffs().isNotEmpty);
    await pumpEventQueue();

    expect(handOffs().single.heard, "Find my notes file");
    expect(client.sent, hasLength(1));

    driver.tell("It is at ~/notes.txt");
    await until(() => rests() > 0);

    expect(client.sent, hasLength(2));
    final messages = client.sent.last;
    final answer = messages.firstWhere((m) => m.role == LlmRole.tool);
    expect(answer.toolCallId, "c1");
    expect(messages.last.text, startsWith("It is at ~/notes.txt"));
  });

  test("a hand-off with nothing new from the user hands off nothing, and "
      "the report is never handed off", () async {
    build(
      (at) => switch (at) {
        0 => said("", calls: [handOff]),
        1 => said("", calls: [handOff]),
        _ => said("finish ok"),
      },
    );
    await driver.open("");
    driver.tell("Find my notes file");
    await until(() => handOffs().isNotEmpty);
    driver.report("The agent found ~/notes.txt");
    await until(() => rests() > 0);

    expect(handOffs().single.heard, "Find my notes file");
    expect(answers().single.heard, isEmpty, reason: "the hand-off said it");
    expect(client.sent, hasLength(3));
    final answer = client.sent.last.lastWhere((m) => m.role == LlmRole.tool);
    expect(answer.text, nothingToHandOff);
  });

  test("a hand-off beside a finish is handed off, ahead of it", () async {
    build((_) => said("finish Started it.", calls: [handOff]));
    await finishes("Find my notes");

    final [handed, answer, ...] = [
      for (final event in events)
        if (event is! Working) event,
    ];
    expect((handed as HandedOff).heard, "Find my notes");
    expect((answer as Answered).said, "Started it.");
  });

  test("a hand-off carries what was asked, not what was typed since the "
      "model was", () async {
    build((at) {
      if (at == 0) driver.tell("And be quick");
      return said("", calls: [handOff]);
    });
    await driver.open("");
    driver.tell("Find my notes");
    await until(() => handOffs().length == 2);

    expect(handOffs().map((e) => e.heard), ["Find my notes", "And be quick"]);
  });

  test("a new instruction goes on from the ones before", () async {
    build((_) => said("finish ok"));
    await finishes("First");
    await pumpEventQueue();
    driver.tell("Second");
    await until(() => client.sent.length == 2);

    final [system, first, answer, second] = client.sent.last;
    expect(system.role, LlmRole.system);
    expect(first.text, startsWith("First"));
    expect(answer.role, LlmRole.assistant);
    expect(second.text, startsWith("Second"));
  });

  test("the oldest of many instructions are forgotten, from a picture "
      "on", () async {
    build((_) => said("finish ok"));
    await driver.open("");
    const asks = PictureHistory.keptMessages;
    for (var i = 0; i < asks; i++) {
      driver.tell("Ask $i.");
      await until(() => rests() == i + 1);
      await pumpEventQueue();
    }

    final [system, oldest, ...] = client.sent.last;
    expect(system.role, LlmRole.system);
    expect(oldest.role, LlmRole.user);
    expect(client.sent.last, hasLength(PictureHistory.keptMessages + 2));
    expect(client.sent.last.last.text, startsWith("Ask ${asks - 1}."));
  });

  test("only the last three pictures are kept, whatever a message looks "
      "like", () async {
    build((at) => said(at < 4 ? "sleep 1" : "finish ok"));
    await finishes("${PictureHistory.earlierPicture}\nGo");

    final users = client.sent.last.where((m) => m.role == LlmRole.user);
    expect(users, hasLength(5));
    expect(users.map((m) => m.attachments.length), [0, 0, 1, 1, 1]);
    expect(
      users.take(2).map((m) => m.text),
      everyElement(startsWith(PictureHistory.earlierPicture)),
    );
  });

  test("stop cancels the request under way and lets go", () async {
    build((_) => said("finish ok"));
    client.silent.add(0);
    await driver.open("");
    driver.tell("Go");
    await until(() => client.sent.isNotEmpty);
    await driver.hush();
    await pumpEventQueue();

    expect(client.cancelled, 1);
    expect(host.log, contains("release all"));

    driver.tell("Again");
    await until(() => rests() > 0);
    expect(client.sent, hasLength(2));
  });

  const overloaded = LlmException(
    "overloaded",
    statusCode: 529,
    retryable: true,
  );

  test("a passing failure asks again, with the same words and a new "
      "picture", () async {
    build((at) => at == 0 ? const [] : said("finish ok"));
    client.failing[0] = overloaded;
    await finishes("Go");

    expect(done, isFalse);
    expect(client.sent, hasLength(2));
    final [_, user] = client.sent.last;
    expect(user.text, startsWith("Go"));
    expect(user.attachments.single.bytes, [2]);
  });

  test("a reply cut short keeps what it did, and drops its unfinished "
      "line", () async {
    build(
      (at) => at == 0
          ? const [LlmTextChunk("move 400,200\nclick\ntext hel")]
          : said("finish ok"),
    );
    client.failing[0] = overloaded;
    await finishes("Go");

    expect(host.acts, ["left click x1 at 200.0,100.0", "release all"]);
    expect(client.sent.last.last.text, contains(ScreenshotDriver.cutShort));
  });

  test("a failure that does not pass ends it", () async {
    build((_) => const []);
    client.failing.addAll({for (var i = 0; i < 9; i++) i: overloaded});
    await driver.open("");
    driver.tell("Go");
    await until(() => done);

    expect(client.sent, hasLength(3));
    expect(errors.single, overloaded);
  });

  test("a failure that cannot pass is not tried again", () async {
    build((_) => const []);
    client.failing[0] = const LlmException("bad key", statusCode: 401);
    await driver.open("");
    driver.tell("Go");
    await until(() => done);

    expect(client.sent, hasLength(1));
  });

  test("stop cuts the wait before a retry short", () async {
    final waiting = Completer<void>();
    retry = RetryPolicy(
      rounds: 2,
      wait: (_, stopped) {
        waiting.complete();
        return stopped;
      },
    );
    build((_) => const []);
    client.failing[0] = overloaded;
    await driver.open("");
    driver.tell("Go");
    await waiting.future;
    await driver.hush();
    await pumpEventQueue();

    expect(client.sent, hasLength(1));
    expect(errors, isEmpty);
  });

  group("the microphone", () {
    test("opens ears whose words are told, and shuts them", () async {
      final ears = FakeEars();
      listen = () async => ears;
      build((_) => said("finish ok"));
      await driver.open("");
      driver.setMicrophone(true);
      await pumpEventQueue();
      expect(ears.listening, isTrue);

      ears.heard.add(const VoiceHeard("Click it"));
      await until(() => rests() > 0);
      expect(answers().single.heard, "Click it");

      driver.setMicrophone(false, finish: true);
      await pumpEventQueue();
      expect(ears.listening, isFalse);

      await driver.close();
      expect(ears.disposed, isTrue);
    });

    test("that cannot be had says why and ends nothing, and may be tried "
        "again", () async {
      final ears = FakeEars();
      listen = () async =>
          throw const LiveFailure(Verbatim("No microphone here."));
      build((_) => said("finish ok"));
      await driver.open("");
      driver.setMicrophone(true);
      await pumpEventQueue();

      expect("${(events.single as Deafened).why}", "No microphone here.");
      expect(done, isFalse);

      listen = () async => ears;
      driver.setMicrophone(true);
      await pumpEventQueue();
      expect(ears.listening, isTrue);
    });

    test("that arrives once the driver closed is let go", () async {
      final ears = FakeEars();
      final late = Completer<ListeningSession>();
      listen = () => late.future;
      build((_) => said("finish ok"));
      await driver.open("");
      driver.setMicrophone(true);
      await driver.close();
      late.complete(ears);
      await pumpEventQueue();

      expect(ears.disposed, isTrue);
      expect(ears.listening, isFalse);
    });
  });

  group("what is said while a prompt waits", () {
    /// The model's call of [AnswerTool].
    List<LlmChunk> answering(String answer) => said(
      "",
      calls: [
        LlmToolCall(
          id: "a",
          name: AnswerTool.name,
          argumentsJson: '{"prompt":1,"answer":"$answer"}',
        ),
      ],
    );

    test("is read as their answer, the driving model not told", () async {
      build((_) => answering("allow"));
      await driver.open("");
      driver.ask("Prompt 1: may it click?");
      expect(client.sent, isEmpty);

      driver.tell("yes please");
      await until(() => events.whereType<PromptAnswered>().isNotEmpty);

      final answer = events.whereType<PromptAnswered>().single;
      expect(answer.heard, "yes please");
      expect((answer.prompt, answer.answer), (1, "allow"));
      expect(client.sent.single.first.text, contains("may it click?"));
      expect(host.captures, 0);
    });

    test("goes to the driving model where it is no answer", () async {
      build(
        (at) => at == 0
            ? said(
                "",
                calls: [
                  const LlmToolCall(
                    id: "h",
                    name: HandOffTool.name,
                    argumentsJson: "{}",
                  ),
                ],
              )
            : said("finish ok"),
      );
      await driver.open("");
      driver.ask("Prompt 1: may it click?");
      driver.tell("Use Safari instead");
      await until(() => rests() > 0);

      expect(events.whereType<PromptAnswered>(), isEmpty);
      expect(answers().single.heard, "Use Safari instead");
    });

    test("is the driving model's again once none waits", () async {
      build((_) => said("finish ok"));
      await driver.open("");
      driver
        ..ask("Prompt 1: may it click?")
        ..ask(null)
        ..tell("Click it");
      await until(() => rests() > 0);
      expect(host.captures, 1);
    });
  });

  test("close ends the events once", () async {
    build((_) => said("finish ok"));
    await driver.open("");
    await driver.close();
    await driver.close();
    await pumpEventQueue();

    expect(events.whereType<LiveEnded>(), hasLength(1));
    expect(done, isTrue);
    expect(host.log, isNot(contains("ghost hide")), reason: "the app's to do");
  });
}
