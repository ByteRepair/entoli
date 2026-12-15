import "dart:async";

import "package:entoli_core/agent/llm/live_tools.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/spoken_chat_session.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter_test/flutter_test.dart";

import "../../../fake_talker.dart";
import "../../../fakes.dart";

void main() {
  late FakeTalker talker;
  late FakeVoiceSession voice;
  late LiveSession session;
  late List<LiveEvent> events;

  setUp(() async {
    talker = FakeTalker();
    voice = FakeVoiceSession();
    session = SpokenChatSession(talker, "talker", () async => voice);
    await session.open("Be brief.");
    events = [];
    session.events.listen(events.add);
    addTearDown(session.close);
  });

  Future<void> hears(String text) async {
    voice.hear(text);
    await pumpEventQueue();
  }

  Future<void> fallsSilent() async {
    voice.fallSilent();
    await pumpEventQueue();
  }

  /// What the last request said, as role and text.
  List<(LlmRole, String)> lastAsked() => [
    for (final m in talker.asked.last) (m.role, m.text),
  ];

  test("a reply is spoken by the sentence while it is written", () async {
    await hears("hello");
    expect(lastAsked(), [
      (LlmRole.system, "Be brief."),
      (LlmRole.user, "hello"),
    ]);
    expect(talker.offered.map((t) => t.name), [handOffName, staySilentName]);

    talker.says("Good **morning** to you. What shall");
    await pumpEventQueue();
    expect(voice.spoken, ["Good morning to you."]);
    expect(events.whereType<ReplyStarted>(), hasLength(1));

    talker.says(" we do today?");
    talker.ends();
    await pumpEventQueue();
    expect(voice.spoken, ["Good morning to you.", "What shall we do today?"]);
    expect(events.whereType<ReplyEnded>(), isEmpty);

    await fallsSilent();
    expect(events.last, isA<ReplyEnded>());
    final captions = events.whereType<CaptionHeard>();
    expect(captions.where((c) => c.finished).map((c) => (c.speaker, c.text)), [
      (LiveSpeaker.user, "hello"),
      (LiveSpeaker.assistant, "Good morning to you. What shall we do today?"),
    ]);
  });

  test("silence between two sentences does not end the reply", () async {
    await hears("hello");
    talker.says("One moment please. ");
    await pumpEventQueue();
    await fallsSilent();
    expect(events.whereType<ReplyEnded>(), isEmpty);

    talker.says("Here it is.");
    talker.ends();
    await pumpEventQueue();
    await fallsSilent();
    expect(events.whereType<ReplyEnded>(), hasLength(1));
  });

  test("a hand-off is asked, and answered in the next request", () async {
    await hears("list the files");
    talker.says("On it.");
    final id = talker.handsOff("List the files.");
    await pumpEventQueue();
    await fallsSilent();
    final asked = events.whereType<HandOffAsked>().single;
    expect((asked.id, asked.request), (id, "List the files."));

    session.completeHandOff(id, "[Agent] Two files.");
    expect(talker.asked, hasLength(1));
    session.askReply();
    final [_, _, reply, answer, result] = talker.asked.last;
    expect((reply.text, reply.toolCalls.single.id), ("On it.", id));
    expect((answer.role, answer.toolCallId), (LlmRole.tool, id));
    expect((result.role, result.text), (LlmRole.user, "[Agent] Two files."));
  });

  test("an empty hand-off is sent back once, and not again", () async {
    await hears("do it");
    talker.calls(handOffName, {"request": " "});
    await pumpEventQueue();
    expect(talker.asked, hasLength(2));
    talker.calls(handOffName, {"request": " "});
    await pumpEventQueue();
    expect(talker.asked, hasLength(2));
    expect(events.whereType<HandOffAsked>(), isEmpty);

    // Nor does it take an ask made meanwhile with it.
    session.askReply();
    session.askReply();
    talker.calls(handOffName, {"request": " "});
    await pumpEventQueue();
    expect(talker.asked, hasLength(4));
  });

  test("what is told meanwhile goes after the reply it interrupted", () async {
    await hears("hello");
    session.tell("[Agent] Reading.");
    session.tell("[Agent] Done.");
    talker.says("Hi.");
    talker.ends();
    await pumpEventQueue();
    await fallsSilent();
    session.askReply();

    // One message for both: some models' templates refuse two in a row.
    expect(lastAsked().skip(2), [
      (LlmRole.assistant, "Hi."),
      (LlmRole.user, "[Agent] Reading.\n\n[Agent] Done."),
    ]);
  });

  test("an ask waits for the reply under way, and can be taken back", () async {
    await hears("hello");
    session.askReply();
    session.withdrawAsk();
    session.askReply();
    expect(talker.asked, hasLength(1));
    talker.says("Hi.");
    talker.ends();
    await pumpEventQueue();
    await fallsSilent();
    expect(talker.asked, hasLength(2));

    session.askReply();
    session.withdrawAsk();
    talker.calls(staySilentName);
    await pumpEventQueue();
    expect(talker.asked, hasLength(2));
    expect(voice.spoken, ["Hi."]);
  });

  test("starting to speak cuts the reply, and the model knows", () async {
    await hears("hello");
    talker.says("It is a long story. It began");
    await pumpEventQueue();
    voice.begin();
    await pumpEventQueue();

    expect(voice.hushed, 1);
    expect(talker.dropped, isTrue);
    expect(events.last, isA<UserSpoke>());
    expect(events.whereType<ReplyEnded>(), hasLength(1));
    final begun = (events.last as UserSpoke).captionId;

    session.askReply();
    expect(talker.asked, hasLength(1), reason: "the user is still speaking");
    await hears("never mind");
    expect(events.whereType<CaptionHeard>().last.id, begun);
    final [_, _, reply, after] = lastAsked();
    expect(reply, (LlmRole.assistant, "It is a long story."));
    expect(after.$2, contains("cut you off"));
    expect(after.$2, endsWith("never mind"));
  });

  test("a noise that came to nothing leaves the answer owed", () async {
    await hears("hello");
    voice.begin();
    await pumpEventQueue();
    expect(talker.dropped, isTrue);
    voice.comeToNothing();
    await pumpEventQueue();

    expect(talker.asked, hasLength(2));
    expect(lastAsked().last, (LlmRole.user, "hello"));
  });

  test("shutting the microphone ends what was being said", () async {
    session.setMicrophone(true);
    voice.begin();
    await pumpEventQueue();
    session.askReply();
    expect(talker.asked, isEmpty);

    session.setMicrophone(false);
    expect(voice.listening, isFalse);
    expect(talker.asked, hasLength(1));
  });

  test("a failed reply is said, and the conversation goes on", () async {
    await hears("hello");
    talker.fails(const LlmException("Too many requests."));
    await pumpEventQueue();
    expect(
      events.whereType<ReplyFailed>().single.error,
      contains("Too many requests."),
    );

    await hears("are you there");
    expect(talker.asked, hasLength(2));
  });

  test("a voice that fails ends the session", () async {
    await hears("hello");
    voice.fail("The microphone was interrupted.");
    await pumpEventQueue();
    expect((events.last as LiveEnded).error, "The microphone was interrupted.");
    expect(talker.dropped, isTrue);
  });

  test("a session closed as it opens lets the device go", () async {
    final opening = Completer<VoiceSession>();
    final late = SpokenChatSession(talker, "talker", () => opening.future);
    final opened = late.open("Be brief.");
    await late.close();
    opening.complete(voice);
    await opened;
    expect(voice.disposed, isTrue);
  });
}
