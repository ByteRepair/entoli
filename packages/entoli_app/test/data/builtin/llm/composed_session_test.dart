import "package:entoli_core/agent/llm/composed_session.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:flutter_test/flutter_test.dart";

import "../../../fakes.dart";
import "../builtin_fakes.dart";

void main() {
  late FakeVoiceSession voice;
  late FakeLlmClient model;
  late ComposedSession session;
  late List<LiveEvent> events;

  Future<void> open(List<List<LlmChunk>> turns) async {
    voice = FakeVoiceSession();
    model = FakeLlmClient(turns);
    session = ComposedSession(model, "quick", () async => voice);
    events = [];
    session.events.listen(events.add);
    await session.open(const LiveBrief("Be brief."));
  }

  tearDown(() => session.close());

  LlmCompletion said(String text, [List<LlmToolCall> calls = const []]) =>
      LlmCompletion(
        message: LlmMessage(
          role: LlmRole.assistant,
          text: text,
          toolCalls: calls,
        ),
      );

  const handOff = LlmToolCall(
    id: "call_1",
    name: "hand_off",
    argumentsJson: "{}",
  );

  test("what is heard is answered aloud, a sentence at a time", () async {
    await open([
      [
        const LlmTextChunk("Well, thanks. "),
        const LlmTextChunk("And you?"),
        said("Well, thanks. And you?"),
      ],
    ]);
    voice.hear("how are you");
    await pumpEventQueue();

    expect(voice.spoken, ["Well, thanks.", "And you?"]);
    final answered = events.whereType<Answered>().single;
    expect(answered.heard, "how are you");
    expect(answered.said, "Well, thanks. And you?");
    expect(model.calls.single.tools.map((tool) => tool.name), [
      "hand_off",
      "answer_prompt",
      "remain_silent",
    ]);
    expect(model.sent.single.map((m) => (m.role, m.text)), [
      (LlmRole.system, "Be brief."),
      (LlmRole.user, "how are you"),
    ]);
  });

  test("told what came of work once closed, it asks nothing", () async {
    await open([
      [
        said("", const [handOff]),
      ],
    ]);
    voice.hear("what is the weather");
    await pumpEventQueue();

    await session.close();
    session.report("On it.", to: const HandedOff("call_1", heard: ""));
    await pumpEventQueue();
    expect(model.sent, hasLength(1));
  });

  test("a hand-off carries the user's words, and its answer is said", () async {
    await open([
      [
        said("", const [handOff]),
      ],
      [const LlmTextChunk("It is sunny."), said("It is sunny.")],
    ]);
    voice.hear("what is the weather");
    await pumpEventQueue();

    final handed = events.whereType<HandedOff>().single;
    expect((handed.id, handed.heard), ("call_1", "what is the weather"));
    expect(model.sent, hasLength(1));

    session.report(
      "Sunny, 24 degrees.",
      to: const HandedOff("call_1", heard: ""),
    );
    await pumpEventQueue();

    expect(model.sent.last.last.role, LlmRole.tool);
    expect(model.sent.last.last.toolCallId, "call_1");
    expect(model.sent.last.last.text, "Sunny, 24 degrees.");
    expect(voice.spoken, ["It is sunny."]);
    // Telling what the agent found answers nothing the user said.
    expect(events.whereType<Answered>().single.heard, "");
  });

  test(
    "nothing is asked of the model while a hand-off is unanswered",
    () async {
      await open([
        [
          said("", const [handOff]),
        ],
        [said("Noted.")],
      ]);
      voice.hear("fix the build");
      await pumpEventQueue();
      voice.hear("and run the tests");
      await pumpEventQueue();
      expect(model.sent, hasLength(1));

      session.report(
        "The agent has started on it.",
        to: const HandedOff("call_1", heard: ""),
      );
      await pumpEventQueue();
      expect(model.sent.last.last.text, "and run the tests");
    },
  );

  test("two calls of one reply are both answered before it goes on", () async {
    await open([
      [
        said("", const [
          LlmToolCall(
            id: "call_2",
            name: AnswerTool.name,
            argumentsJson: '{"prompt": 3, "answer": "deny"}',
          ),
          handOff,
        ]),
      ],
      [said("On it.")],
    ]);
    voice.hear("no, open a pull request");
    await pumpEventQueue();
    final answered = events.first as PromptAnswered;
    final handed = events.last as HandedOff;
    expect((answered.prompt, answered.answer), (3, "deny"));
    expect((answered.heard, handed.heard), ("no, open a pull request", ""));

    session.report("Denied.", to: answered);
    await pumpEventQueue();
    expect(model.sent, hasLength(1));
    session.report("It has started.", to: handed);
    await pumpEventQueue();
    expect(
      model.sent.last.where((m) => m.role == LlmRole.tool).map((m) => m.text),
      ["Denied.", "It has started."],
    );
  });

  test("what it is told before a hand-off is answered follows it", () async {
    await open([
      [
        said("", const [handOff]),
      ],
      [said("On it.")],
    ]);
    voice.hear("fix the build");
    await pumpEventQueue();
    session.report("Reading the log.");
    session.report(
      "The work has started.",
      to: const HandedOff("call_1", heard: ""),
    );
    await pumpEventQueue();

    expect(model.sent.last.map((m) => m.role), [
      LlmRole.system,
      LlmRole.user,
      LlmRole.assistant,
      LlmRole.tool,
      LlmRole.user,
    ]);
    expect(model.sent.last.last.text, contains("Reading the log."));
  });

  test("told something while answering, it finishes first", () async {
    await open([
      [const LlmTextChunk("Ten minutes. "), said("Ten minutes. Or so.")],
      [said("")],
    ]);
    voice.hear("how long");
    await Future<void>.value();
    session.report("Running the tests.");
    await pumpEventQueue();

    expect(model.dropped, 0);
    expect(voice.spoken, ["Ten minutes.", "Or so."]);
    expect(events.whereType<Answered>().single.heard, "how long");
    expect(model.sent, hasLength(2));
    expect(model.sent.last.last.text, contains("Running the tests."));
  });

  test("silence says nothing, and its call is answered", () async {
    const silence = LlmToolCall(
      id: "call_2",
      name: SilenceTool.name,
      argumentsJson: "{}",
    );
    await open([
      [
        said("", const [silence]),
      ],
      [said("Nearly there.")],
    ]);
    session.report("Running the tests.");
    await pumpEventQueue();
    expect(voice.spoken, isEmpty);
    expect(model.sent, hasLength(1));

    voice.hear("how is it going");
    await pumpEventQueue();
    final answer = model.sent.last.singleWhere((m) => m.role == LlmRole.tool);
    expect((answer.toolCallId, answer.text), ("call_2", SilenceTool.result));
    expect(voice.spoken, ["Nearly there."]);
  });

  test("hushing stops the speech and the answer being written", () async {
    await open([<LlmChunk>[]]);
    model.silences.add(0);
    voice.hear("tell me a story");
    await pumpEventQueue();

    session.hush();
    await pumpEventQueue();
    expect(model.dropped, 1);
    expect(voice.hushed, 1);
  });

  test("a lent tool runs, and the model is asked again with a fresh "
      "picture, the one before it dropped", () async {
    voice = FakeVoiceSession();
    model = FakeLlmClient([
      [
        said("Opening it.", const [
          LlmToolCall(
            id: "call_d",
            name: "desktop",
            argumentsJson: '{"commands":"click left"}',
          ),
        ]),
      ],
      [said("It is open.")],
    ]);
    final tool = FakeLentTool(result: "#1 click left -> done");
    session = ComposedSession(model, "seeing", () async => voice);
    events = [];
    session.events.listen(events.add);
    await session.open(LiveBrief("Drive.", tools: [tool], sight: FakeSight()));
    voice.hear("open the calculator");
    await pumpEventQueue();

    expect(tool.runs.single["commands"], "click left");
    expect(model.calls.first.tools.map((t) => t.name), contains("desktop"));
    final [first, second] = model.sent;
    expect(first.last.text, "picture 1");
    expect(first.last.attachments.single.bytes, [1]);
    expect(second.where((m) => m.attachments.isNotEmpty), hasLength(1));
    expect(second.last.text, "picture 2");
    expect(
      second.firstWhere((m) => m.role == LlmRole.tool).text,
      "#1 click left -> done",
    );
    expect(voice.spoken, ["Opening it.", "It is open."]);
  });
}
