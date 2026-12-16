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
    await session.open("Be brief.");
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
    expect(model.calls.single.tools.single.name, "hand_off");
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
    session.report("On it.", handOff: "call_1");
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

    session.report("Sunny, 24 degrees.", handOff: "call_1");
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

      session.report("The agent has started on it.", handOff: "call_1");
      await pumpEventQueue();
      expect(model.sent.last.last.text, "and run the tests");
    },
  );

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
}
