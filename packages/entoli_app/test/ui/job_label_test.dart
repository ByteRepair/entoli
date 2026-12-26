import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:entoli_core/transcript/activities/command.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/view/chat/activity/activity.dart";

import "../harness.dart";

/// [activity] for [run] on its own, outside a message's layout.
class ActivityRunView extends ConsumerWidget {
  const ActivityRunView({super.key, required this.activity, required this.run});

  final Activity activity;
  final Run run;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ActivityNodeView(activity.node(WidgetReader(ref), run));
}

void main() {
  const call = ToolCall(
    id: "c1",
    name: "bash",
    argumentsJson: '{"command":"npm run dev","background":true}',
  );
  const result = ToolResult(
    callId: "c1",
    returnCode: 0,
    output: "Started",
    jobId: 1,
  );

  Future<(TestApp, String)> seed(WidgetTester tester) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    final chatId = await io(tester, () async {
      final chat = await app.repo.createChat();
      final at = DateTime(2026);
      await app.repo.append(chat.state.id, [
        ...recordsOf([
          Message(
            id: "m1",
            role: MessageRole.assistant,
            createdAt: at,
            parts: const [
              MessagePart.toolCall(toolCall: call),
              MessagePart.toolResult(result: result),
            ],
          ),
        ]),
        ChatRecord.turnEnd(messageId: "m1", reason: TurnEnd.done),
      ]);
      return chat.state.id;
    });
    return (app, chatId);
  }

  testWidgets("a job reads as running, then as how it ended, and its drawer "
      "keeps the end of the log", (tester) async {
    final (app, chatId) = await seed(tester);
    await app.pump(
      tester,
      Scaffold(
        body: ActivityRunView(
          activity: const BashActivity(),
          run: Run(chatId: chatId, callId: "c1", call: call, result: result),
        ),
      ),
    );
    // Neither running nor ended: the app it ran under has gone.
    expect(
      find.text("Background job ended with the app: npm run dev"),
      findsOneWidget,
    );

    final jobs = app.backend.jobsOf(chatId);
    jobs.jobs.value = [
      const ShellJob(
        id: 1,
        callId: "c1",
        command: "npm run dev",
        logPath: "/w/l",
        pid: 7,
      ),
    ];
    await tester.pump();
    expect(find.text("Running in the background: npm run dev"), findsOneWidget);

    jobs.end(
      callId: "c1",
      command: "make",
      end: const JobEnd(jobId: 1, exitCode: 1, tail: "listening\nboom"),
    );
    jobs.jobs.value = const [];
    // The room applies it once its load is in, which is real I/O.
    await settleIo(tester);
    expect(
      find.text("Background job exited with code 1: npm run dev"),
      findsOneWidget,
    );

    await tester.tap(find.textContaining("exited with code 1"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Background job 1"), findsOneWidget);
    expect(find.text("Exited with code 1"), findsOneWidget);
    expect(find.text("listening\nboom"), findsOneWidget);
    expect(find.text("Open log"), findsOneWidget);
  });

  testWidgets("a call that asked for the background but ran in the foreground "
      "is drawn as a call", (tester) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    await app.pump(
      tester,
      Scaffold(
        body: ActivityRunView(
          activity: const BashActivity(),
          run: const Run(
            chatId: "chat-1",
            callId: "c1",
            call: call,
            result: ToolResult(callId: "c1", returnCode: 0, output: "ok"),
          ),
        ),
      ),
    );
    expect(find.text("Used tool: bash"), findsOneWidget);
  });

  testWidgets("a running call's drawer offers Stop and Run in the background", (
    tester,
  ) async {
    const running = ToolCall(
      id: "c1",
      name: "bash",
      argumentsJson: '{"command":"npm run dev"}',
    );
    final app = TestApp.create();
    addTearDown(app.dispose);
    final chatId = await io(tester, () async {
      final chat = await app.repo.createChat();
      await app.repo.append(
        chat.state.id,
        recordsOf([
          Message(
            id: "m1",
            role: MessageRole.assistant,
            createdAt: DateTime(2026),
            parts: const [MessagePart.toolCall(toolCall: running)],
          ),
        ]),
      );
      return chat.state.id;
    });
    await app.pump(
      tester,
      Scaffold(
        body: ActivityRunView(
          activity: const BashActivity(),
          run: Run(chatId: chatId, callId: "c1", call: running, result: null),
        ),
      ),
      settle: false,
    );
    await settleIo(tester);

    // The call the chat is waiting on: a job whose end the call answers.
    final jobs = app.backend.jobsOf(chatId);
    jobs.jobs.value = [
      const ShellJob(
        id: 1,
        callId: "c1",
        command: "npm run dev",
        logPath: "/w/l",
        pid: 7,
        blocking: true,
      ),
    ];
    await tester.pump();

    await tester.tap(find.text("Using tool: bash"));
    await tester.pump();
    // The drawer opens over the chat, whose room reads its view as the task
    // runs: whatever the call can do comes from there.
    await settleIo(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Stop"), findsOneWidget);
    expect(find.text("Run in the background"), findsOneWidget);

    await tester.tap(find.text("Run in the background"));
    await tester.pump();
    expect(jobs.backgrounded, ["c1"]);
  });
}
