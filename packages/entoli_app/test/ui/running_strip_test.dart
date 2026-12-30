import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/view/fonts.dart" show monoFamily;
import "package:entoli_app/app/devices/chat.dart" show chatViewProvider;
import "package:entoli_app/ui/chat/widgets/running_strip.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  ShellJob job(int id, String command, {String? description}) => ShellJob(
    id: id,
    callId: "c$id",
    command: command,
    description: description,
    logPath: "/w/.entoli-jobs/$id.log",
    pid: 4000 + id,
  );

  /// A real chat whose room feeds the strip, as the turn bar does.
  Future<(TestApp, String, FakeShellJobs)> pumpStrip(
    WidgetTester tester, {
    List<ChatRecord> records = const [],
  }) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    final chatId = await io(tester, () async {
      final chat = await app.repo.createChat();
      if (records.isNotEmpty) await app.repo.append(chat.state.id, records);
      return chat.state.id;
    });
    await app.pump(
      tester,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) =>
              RunningStrip(view: ref.watch(chatViewProvider(chatId))),
        ),
      ),
      settle: false,
    );
    // The room's load; nothing spins yet, so this settles.
    await settleIo(tester);
    return (app, chatId, app.backend.jobsOf(chatId));
  }

  // A running pill spins, so nothing settles: pump through the drawer's
  // entrance instead.
  Future<void> open(WidgetTester tester, String pill) async {
    await tester.tap(find.text(pill));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets(
    "jobs are one group, which a tap opens to a pill each and closes",
    (tester) async {
      final (_, _, jobs) = await pumpStrip(tester);
      expect(find.textContaining("running"), findsNothing);

      jobs.jobs.value = [job(1, "npm run dev"), job(2, "make watch")];
      await tester.pump();
      expect(find.text("2 background tasks running"), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);

      await open(tester, "2 background tasks running");
      expect(find.byType(ActionChip), findsNWidgets(2));

      await open(tester, "2 background tasks running");
      expect(find.byType(ActionChip), findsNothing);
    },
  );

  testWidgets("a job a call waits on is drawn in the reply, not as a pill", (
    tester,
  ) async {
    final (_, _, jobs) = await pumpStrip(tester);
    jobs.jobs.value = [
      job(1, "npm run dev").copyWith(blocking: true),
      job(2, "make watch"),
    ];
    await tester.pump();

    expect(find.text("1 background task running"), findsOneWidget);
    expect(find.text("2 background tasks running"), findsNothing);
  });

  testWidgets("a mouse wheel scrolls the row sideways", (tester) async {
    final (_, _, jobs) = await pumpStrip(tester);
    jobs.jobs.value = [
      for (var i = 1; i <= 12; i++) job(i, "server-$i --watch"),
    ];
    await tester.pump();
    await open(tester, "12 background tasks running");
    final scroll = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;
    expect(scroll.offset, 0);

    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: tester.getCenter(find.text("12 background tasks running")),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pump();
    expect(scroll.offset, 120);
  });

  testWidgets("a job's pill is named by the model's description, or its "
      "command where it gave none", (tester) async {
    final (_, _, jobs) = await pumpStrip(tester);
    jobs.jobs.value = [
      job(1, "npm run dev", description: "Run the dev server"),
      job(2, "make watch"),
    ];
    await tester.pump();

    await open(tester, "2 background tasks running");
    expect(find.text("Run the dev server"), findsOneWidget);
    expect(find.text("make watch"), findsOneWidget);
    expect(find.text("npm run dev"), findsNothing);
    // The model's words are prose; the command fallback is drawn as one.
    expect(
      tester.widget<Text>(find.text("Run the dev server")).style?.fontFamily,
      isNot(monoFamily),
    );
    expect(
      tester.widget<Text>(find.text("make watch")).style?.fontFamily,
      monoFamily,
    );

    // The drawer is the job's, so it still says what it runs.
    await open(tester, "Run the dev server");
    expect(find.text("Background job 1"), findsOneWidget);
    expect(find.text("npm run dev"), findsOneWidget);
  });

  testWidgets("a pill opens the command and its log, and Stop stops it", (
    tester,
  ) async {
    final (_, _, jobs) = await pumpStrip(tester);
    jobs.jobs.value = [job(1, "npm run dev")];
    jobs.logs[1] = "listening on :3000\n";
    await tester.pump();

    await open(tester, "1 background task running");
    await open(tester, "npm run dev");
    expect(find.text("Background job 1"), findsOneWidget);
    // Live, so it ends on the streaming caret.
    expect(find.textContaining("listening on :3000"), findsOneWidget);
    expect(find.text("Running · pid 4001"), findsOneWidget);

    await tester.tap(find.text("Stop"));
    await tester.pump();
    expect(jobs.stopped, [1]);
  });

  testWidgets("a drawer whose job ends says how, keeps the end of the log, "
      "and trades Stop for the whole log", (tester) async {
    final (_, _, jobs) = await pumpStrip(tester);
    jobs.jobs.value = [job(1, "make")];
    jobs.logs[1] = "built\n";
    await tester.pump();
    await open(tester, "1 background task running");
    await open(tester, "make");

    // The end, then the backend dropping it, as the backend sends them.
    jobs.end(
      callId: "c1",
      command: "make",
      end: const JobEnd(jobId: 1, exitCode: 0, tail: "built"),
    );
    jobs.jobs.value = const [];
    await tester.pump();
    expect(find.text("Exited with code 0"), findsOneWidget);
    expect(find.text("built"), findsOneWidget);
    expect(find.text("Stop"), findsNothing);
    expect(find.text("Open log"), findsOneWidget);
    expect(find.textContaining("background task"), findsNothing);
  });

  testWidgets("sub-agents are a group beside the jobs, and a sub-agent's pill "
      "opens its drawer", (tester) async {
    final at = DateTime.utc(2026);
    final reply = Message(
      id: "r1",
      role: MessageRole.assistant,
      createdAt: at,
      parts: const [
        ToolCallPart(
          toolCall: ToolCall(
            id: "c1",
            name: "task",
            argumentsJson: '{"agent":"explore","prompt":"find the parser"}',
          ),
        ),
      ],
    );
    final (app, chatId, jobs) = await pumpStrip(
      tester,
      records: [
        ...recordsOf([reply]),
        ChatRecord.turnEnd(messageId: "r1", reason: TurnEnd.done),
      ],
    );
    final chat = (await io(tester, () => app.repo.openChat(chatId)));
    await app.pump(
      tester,
      Scaffold(
        body: RunningStrip(
          view: ChatViewState(
            chat: chat,
            runningJobs: {"c9": job(9, "npm run dev")},
            runningSubAgents: {
              "c1": const RunningSubAgent(
                id: "c1",
                callId: "c1",
                agent: "explore",
                prompt: "find the parser",
              ),
            },
          ),
        ),
      ),
      settle: false,
    );
    expect(find.text("1 background task running"), findsOneWidget);
    expect(find.text("1 sub-agent running"), findsOneWidget);

    await open(tester, "1 sub-agent running");
    await open(tester, "@explore");
    expect(find.text("Sub-agent @explore"), findsOneWidget);
    expect(find.text("find the parser"), findsOneWidget);
  });
}
