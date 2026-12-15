import "package:entoli_app/app/voice/agent_report.dart";
import "package:entoli_app/app/voice/live_captions.dart";
import "package:entoli_app/app/voice/live_hand_offs.dart";
import "package:entoli_app/app/voice/live_reports.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

/// What is told of a turn as it is written, over a clock of the test's own.
void main() {
  late FakeLiveSession session;
  late LiveReports reports;
  late ChatViewState now;

  setUp(() {
    session = FakeLiveSession();
    final stage = FakeVoiceStage();
    reports = LiveReports(
      session,
      LiveHandOffs(session, stage, LiveCaptions(stage)),
    );
    now = ChatViewState(chat: Chat(state: makeState("c")));
    reports.join(now);
  });

  void turn(List<MessagePart> parts, {bool running = true}) {
    final was = now;
    now = ChatViewState(
      isRunning: running,
      chat: now.chat!.copyWith(
        messages: [
          Message(
            id: "a",
            role: MessageRole.assistant,
            createdAt: DateTime(2026),
            author: "@athena",
            parts: parts,
          ),
        ],
      ),
    );
    reports.follow(was, now);
  }

  const call = MessagePart.toolCall(
    toolCall: ToolCall(id: "1", name: "bash", argumentsText: "ls"),
  );
  MessagePart text(String text) => MessagePart.text(text: text);

  test("what a call follows is progress, told once it has gathered", () {
    fakeAsync((clock) {
      turn([text("Looking.")]);
      clock.elapse(LiveReports.gatherFor);
      expect(session.told, isEmpty, reason: "it may yet be the answer");

      turn([text("Looking."), call]);
      turn([text("Looking."), call, text("Now the tests."), call]);
      expect(session.told, isEmpty);
      clock.elapse(LiveReports.gatherFor);
      expect(session.told, [
        AgentReport.progress("Looking.\n\nNow the tests.").text,
      ]);

      turn([
        text("Looking."),
        call,
        text("Now the tests."),
        call,
        text("All pass."),
      ], running: false);
      expect(session.told.last, AgentReport.answer("All pass.").text);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test("an answer too long to say is told by its ends, as on screen", () {
    turn([]);
    turn([text("start ${"x" * AgentReport.limit} end")], running: false);
    expect(session.told.single, contains("too long to say"));
    expect(session.told.single, allOf(contains("start"), contains("end")));
    expect(session.told.single.length, lessThan(AgentReport.limit + 400));
  });
}
