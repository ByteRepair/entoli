import "dart:async";
import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/background_jobs.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/shell_job.dart";

import "../../fakes.dart";
import "../../harness.dart" show waitFor;
import "builtin_fakes.dart";

void main() {
  late FakeShell shell;
  late BackgroundJobs jobs;
  late ChatInboxes inboxes;
  late String workspace;

  Stream<JobReport> endsOf(String chatId) =>
      inboxes.forChat(chatId).posted.cast<JobReport>();

  BackgroundJobs jobsOver() =>
      BackgroundJobs(const LocalFileSystem(), inboxes = ChatInboxes());

  final finish = saidOnly("done");

  BuiltinAgent agentOver(
    FakeLlmClient client, {
    bool background = true,
    ShellResult Function(String command)? respond,
  }) {
    final tempDir = Directory.systemTemp.createTempSync("background-jobs-test");
    addTearDown(() => tempDir.deleteSync(recursive: true));
    workspace = p.join(tempDir.path, "project", "chats", "chat-1");
    Directory(workspace).createSync(recursive: true);
    shell = FakeShell(
      respond ?? (_) => ok("output"),
      canRunInBackground: background,
    );
    jobs = jobsOver();
    return BuiltinAgent(
      fs: const LocalFileSystem(),
      session: BuiltinSession(),
      client: client,
      shell: shell,
      workspace: workspace,
      projectWorkspace: p.dirname(p.dirname(workspace)),
      model: "fake-model",
      approveMode: ApproveMode.never,
      approve: (_) async => ApprovalResponse.allow,
      answer: (request) => Future.value(request.unanswered),
      backgroundJobs: background ? jobs.forChat("chat-1") : null,
      inbox: inboxes.forChat("chat-1"),
    );
  }

  List<ToolResult> results(List<AgentEvent> events) =>
      events.whereType<ToolResultEvent>().map((e) => e.result).toList();

  Map<String, dynamic>? bashProperties(FakeLlmClient client) =>
      client.calls.first.tools
              .firstWhere((t) => t.name == "bash")
              .schema["properties"]
          as Map<String, dynamic>?;

  test("bash offers background only where the chat can keep a job", () async {
    final offered = FakeLlmClient([
      [finish],
    ]);
    await agentOver(offered).run(userMessage("go")).toList();
    expect(bashProperties(offered), contains("background"));

    final withheld = FakeLlmClient([
      [finish],
    ]);
    await agentOver(
      withheld,
      background: false,
    ).run(userMessage("go")).toList();
    expect(bashProperties(withheld), isNot(contains("background")));
  });

  test("stop ends a job by its number, and says where there is none", () async {
    final client = FakeLlmClient([
      [
        bashCall("npm run dev", extra: {"background": true}),
      ],
      [
        fileCall(stopToolName, {"id": "1"}),
      ],
      [
        fileCall(stopToolName, {"id": 7}),
      ],
      [finish],
    ]);
    final agent = agentOver(client);
    shell.hang.add(backgroundScript("call-1", "npm run dev"));
    final ended = endsOf("chat-1").first;
    final answers = results(await agent.run(userMessage("go")).toList());

    expect(answers[1].output, "Stopped job 1.");
    expect((await ended).end.jobId, 1);
    expect(answers[2].exceptionInfo, contains("No background job 7"));
  });

  test("a background call answers at once with its number and log", () async {
    final client = FakeLlmClient([
      [
        bashCall(
          "npm run dev",
          extra: {"background": true, "description": "Run the dev server"},
        ),
      ],
      [finish],
    ]);
    final agent = agentOver(client);
    shell.hang.add(backgroundScript("call-1", "npm run dev"));
    final events = await agent.run(userMessage("go")).toList();

    expect(shell.ran, [backgroundScript("call-1", "npm run dev")]);
    expect(shell.oneShots, [true]);
    expect(shell.timeouts, [BackgroundJobs.timeout]);
    final result = results(events).single;
    // The job rides on the result as a fact, for the reply to draw as one.
    expect(result.jobId, 1);
    final output = result.output;
    expect(output, contains("job 1"));
    expect(output, contains("`stop` with that number"));
    // Named the way a saved result is: the absolute path the shell sees.
    expect(
      output,
      contains("goes to ${p.join(workspace, ".entoli-jobs", "call-1.log")}:"),
    );

    final job = jobs.forChat("chat-1").jobs.value.single;
    expect(job.pid, 4000);
    expect(job.callId, "call-1");
    expect(job.description, "Run the dev server");
    expect(job.logPath, p.join(workspace, ".entoli-jobs", "call-1.log"));
  });

  test("the next call hears how a job ended, once", () async {
    final client = FakeLlmClient([
      [
        bashCall("serve", id: "c1", extra: {"background": true}),
      ],
      [bashCall("ls", id: "c2")],
      [bashCall("pwd", id: "c3")],
      [finish],
    ]);
    final agent = agentOver(client);
    shell.hang.add(backgroundScript("c1", "serve"));
    // Stopped from the pill between the first call and the second.
    var stopped = false;
    final events = <AgentEvent>[];
    await for (final event in agent.run(userMessage("go"))) {
      events.add(event);
      if (!stopped && event is ToolResultEvent) {
        stopped = true;
        // Ended past reading its log, which is real I/O: waited on, not
        // given one event-queue turn, so the next call hears it.
        final chat = jobs.forChat("chat-1");
        final ended = endsOf("chat-1").first;
        await chat.stop(1);
        await ended;
        await pumpEventQueue();
      }
    }

    final [started, second, third] = results(events);
    expect(started.notes, isEmpty);
    expect(second.notes, ["Background job 1 (`serve`) was stopped."]);
    expect(second.output, "output");
    expect(third.notes, isEmpty);
    expect(jobs.forChat("chat-1").jobs.value, isEmpty);
    // Heard, so nothing is left for the room to wake the agent with.
    expect(inboxes.forChat("chat-1").unheard, isEmpty);
  });

  test("a command killed at its timeout keeps what it printed, and is "
      "pointed at the background", () async {
    final client = FakeLlmClient([
      [bashCall("flutter build apk")],
      [finish],
    ]);
    final events = await agentOver(
      client,
      respond: (_) => const ShellResult(
        returnCode: 130,
        output: "Running Gradle task 'assembleRelease'...\n",
        timedOut: true,
        exceptionInfo:
            "The command timed out after 120s and was interrupted. "
            "Anything it printed before that is above.",
      ),
    ).run(userMessage("build")).toList();

    final result = results(events).single;
    expect(result.output, "Running Gradle task 'assembleRelease'...\n");
    expect(
      result.exceptionInfo,
      "The command timed out after 120s and was interrupted. Anything it "
      "printed before that is above. To run something that takes this "
      "long, start it again with `background: true`: you are told when it "
      "ends.",
    );
  });

  test("the background count follows the jobs nobody waits on", () async {
    final client = FakeLlmClient([
      [
        bashCall("serve", extra: {"background": true}),
      ],
      [finish],
    ]);
    final agent = agentOver(client);
    shell.hang.add(backgroundScript("call-1", "serve"));
    await agent.run(userMessage("go")).toList();

    expect(jobs.background.value["chat-1"], 1);

    shell.finishHung(ok(""));
    await waitFor(
      () => jobs.forChat("chat-1").jobs.value.isEmpty,
      what: "the job's end",
    );
    expect(jobs.background.value, isEmpty);
  });

  test(
    "a job a call waits on is counted once moved to the background",
    () async {
      jobs = jobsOver();
      shell = FakeShell((_) => ok(""), canRunInBackground: true);
      final chat = jobs.forChat("chat-1");
      shell.hang.add("sleep 100");
      ShellRun spawn(String script) =>
          shell.start(script, cwd: "/w", home: "/w", timeout: Duration.zero);
      final action = await chat.start(
        "sleep 100",
        callId: "c1",
        workspace: "/w",
        spawn: spawn,
        blocking: true,
      );
      await pumpEventQueue();
      expect(jobs.background.value, isEmpty);

      expect(await action.background(), isTrue);
      expect(jobs.background.value["chat-1"], 1);

      shell.finishHung(ok(""));
      await waitFor(() => chat.jobs.value.isEmpty, what: "the job's end");
      expect(jobs.background.value, isEmpty);
    },
  );

  test("a job's id is not reused after it ends", () async {
    jobs = jobsOver();
    shell = FakeShell((_) => ok(""), canRunInBackground: true);
    final chat = jobs.forChat("chat-1");
    ShellRun spawn(String script) =>
        shell.start(script, cwd: "/w", home: "/w", timeout: Duration.zero);
    // Ended past reading its log, which is real I/O, and off the list after.
    final ended = endsOf("chat-1").first;
    await chat.start("a", callId: "c1", workspace: "/w", spawn: spawn);
    await ended;
    await pumpEventQueue();
    expect(chat.jobs.value, isEmpty);
    final second = await chat.start(
      "b",
      callId: "c2",
      workspace: "/w",
      spawn: spawn,
    );
    expect(second.job.id, 2);
  });

  test(
    "an end is unheard until a call carries it or a wake tells it",
    () async {
      jobs = jobsOver();
      shell = FakeShell((_) => ok(""), canRunInBackground: true);
      final chat = jobs.forChat("chat-1");
      ShellRun spawn(String script) =>
          shell.start(script, cwd: "/w", home: "/w", timeout: Duration.zero);
      final ends = <JobReport>[];
      for (final id in ["c1", "c2"]) {
        final ended = endsOf("chat-1").first;
        await chat.start("make $id", callId: id, workspace: "/w", spawn: spawn);
        ends.add(await ended);
      }

      final inbox = inboxes.forChat("chat-1");
      expect(inbox.unheard, ends);
      inbox.told(ends.first);
      expect(inbox.unheard, [ends.last]);
      expect(inbox.takeNotes(), [
        "Background job 2 (`make c2`) exited with code 0.",
      ]);
      expect(inbox.unheard, isEmpty);

      // A chat deleted: what it had not heard goes with it.
      final others = ChatInboxes();
      final deleted = others.forChat("chat-2")..post(ends.first);
      await others.closeChat("chat-2");
      expect(deleted.unheard, isEmpty);
      expect(deleted.takeNotes(), isEmpty);
    },
  );

  test("closing a chat kills its jobs", () async {
    final client = FakeLlmClient([
      [
        bashCall("serve", extra: {"background": true}),
      ],
      [finish],
    ]);
    final agent = agentOver(client);
    shell.hang.add(backgroundScript("call-1", "serve"));
    final ended = endsOf("chat-1").toList();
    await agent.run(userMessage("go")).toList();
    await jobs.closeChat("chat-1");
    await inboxes.closeChat("chat-1");
    expect(shell.killed, [backgroundScript("call-1", "serve")]);
    // Killed with the chat: no end to record.
    expect(await ended, isEmpty);
    expect(jobs.forChat("chat-1").jobs.value, isEmpty);
  });

  test("the log tail reads the end of the file", () async {
    jobs = jobsOver();
    final tempDir = Directory.systemTemp.createTempSync("background-log");
    addTearDown(() => tempDir.deleteSync(recursive: true));
    File(p.join(tempDir.path, backgroundLog("c1")))
      ..createSync(recursive: true)
      ..writeAsStringSync("hello\n");
    shell = FakeShell((_) => ok(""), canRunInBackground: true);
    final chat = jobs.forChat("c");
    final job = await chat.start(
      "x",
      callId: "c1",
      workspace: tempDir.path,
      spawn: (script) => shell.start(
        script,
        cwd: tempDir.path,
        home: tempDir.path,
        timeout: Duration.zero,
      ),
    );
    // The fake run has already ended, so the tail is read once and closes.
    await pumpEventQueue();
    expect(await chat.log(job.job).toList(), ["hello\n"]);
  });

  test("a job that ends says how, with the end of its log", () async {
    jobs = jobsOver();
    final tempDir = Directory.systemTemp.createTempSync("background-end");
    addTearDown(() => tempDir.deleteSync(recursive: true));
    File(p.join(tempDir.path, backgroundLog("c1")))
      ..createSync(recursive: true)
      ..writeAsStringSync([for (var i = 1; i <= 15; i++) "line $i"].join("\n"));
    shell = FakeShell(
      (_) => ShellResult(returnCode: 3, output: ""),
      canRunInBackground: true,
    );
    final chat = jobs.forChat("c");
    // Whether the job was still listed as its end went out: the chat must
    // never read it as neither.
    bool? listed;
    endsOf("c").listen((_) => listed = chat.jobs.value.isNotEmpty);
    final ended = endsOf("c").first;
    await chat.start(
      "x",
      callId: "c1",
      workspace: tempDir.path,
      spawn: (script) => shell.start(
        script,
        cwd: tempDir.path,
        home: tempDir.path,
        timeout: Duration.zero,
      ),
    );
    final JobReport(:callId, :command, :end) = await ended;
    expect(callId, "c1");
    expect(command, isNotEmpty);
    expect(end.jobId, 1);
    expect(end.exitCode, 3);
    expect(end.tail, [for (var i = 6; i <= 15; i++) "line $i"].join("\n"));
    expect(listed, isTrue);
    await pumpEventQueue();
    expect(chat.jobs.value, isEmpty);
  });

  group("jobTail", () {
    test("keeps the last ten lines", () {
      expect(jobTail("a\nb\nc\n"), "a\nb\nc");
      expect(
        jobTail([for (var i = 0; i < 20; i++) "$i"].join("\n")),
        [for (var i = 10; i < 20; i++) "$i"].join("\n"),
      );
    });

    test("cuts from the top past a kilobyte, never inside a character", () {
      final tail = jobTail("é" * 2000);
      expect(utf8.encode(tail).length, lessThanOrEqualTo(1024));
      expect(tail, startsWith("…é"));
      expect(tail, endsWith("é"));
    });
  });

  test("a call id that is not a file name still names one log", () {
    expect(backgroundLog("toolu_01/ab:c"), ".entoli-jobs/toolu_01_ab_c.log");
  });

  group("a command the chat waits on", () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync("blocking-job");
      addTearDown(() => tempDir.deleteSync(recursive: true));
      jobs = jobsOver();
      shell = FakeShell((_) => ok(""), canRunInBackground: true);
    });

    /// A run a test prints to and ends by hand, so a blocking job can be
    /// watched while it runs.
    _ChunkedRun spawned() => _ChunkedRun();

    Future<void> until(bool Function() holds, String what) async {
      for (var waited = 0; waited < 3000 && !holds(); waited += 10) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(holds(), isTrue, reason: what);
    }

    test(
      "is a job whose end is the call's own result, and is not reported",
      () async {
        final run = spawned();
        final chat = jobs.forChat("c");
        final action = await chat.start(
          "make",
          callId: "c1",
          workspace: tempDir.path,
          blocking: true,
          spawn: (_) => run,
        );
        expect(chat.jobs.value.single.blocking, isTrue);
        expect(action.canBackground, isTrue);
        expect(action.canStop, isTrue);

        run.print("building...\n");
        final log = File(p.join(tempDir.path, backgroundLog("c1")));
        await until(
          () => log.existsSync() && log.readAsStringSync() == "building...\n",
          "what the command prints copied to its log as it prints",
        );

        run.end(ok("built\n"));
        final result = await action.result;
        expect(result.output, "built\n");
        expect(result.jobId, isNull, reason: "it was never moved along");
        expect(chat.jobs.value, isEmpty);
        expect(inboxes.forChat("c").unheard, isEmpty);
        expect(
          log.existsSync(),
          isFalse,
          reason: "the result carries the output now",
        );
      },
    );

    test(
      "moved to the background answers at once, keeps the log, and reports its end once",
      () async {
        final run = spawned();
        final chat = jobs.forChat("c");
        final action = await chat.start(
          "serve",
          callId: "c1",
          workspace: tempDir.path,
          description: "Serve the app",
          blocking: true,
          spawn: (_) => run,
        );
        run.print("one\n");
        final ended = endsOf("c").first;
        expect(chat.jobs.value.single.description, "Serve the app");

        expect(await action.background(), isTrue);
        expect(action.canBackground, isFalse);
        expect(run.disowned, isTrue, reason: "the chat's state is its own");
        final answer = await action.result;
        expect(answer.jobId, 1);
        expect(answer.output, contains("Started in the background as job 1"));
        final job = chat.jobs.value.single;
        expect(job.blocking, isFalse);
        expect(job.description, "Serve the app");
        expect(inboxes.forChat("c").unheard, isEmpty);

        run.print("two\n");
        run.end(ok(""));
        final report = await ended;
        expect(report.end.jobId, 1);
        expect(report.end.exitCode, 0);
        expect(report.end.tail, "one\ntwo");
        await pumpEventQueue();
        expect(chat.jobs.value, isEmpty);
        final log = File(p.join(tempDir.path, backgroundLog("c1")));
        expect(log.readAsStringSync(), "one\ntwo\n");
      },
    );

    test("the call's own timeout ends it saying it timed out", () async {
      final run = spawned();
      final chat = jobs.forChat("c");
      final action = await chat.start(
        "slow",
        callId: "c1",
        workspace: tempDir.path,
        blocking: true,
        timeout: const Duration(milliseconds: 20),
        spawn: (_) => run,
      );

      final result = await action.result;
      expect(result.timedOut, isTrue);
      expect(result.exceptionInfo, contains("timed out after 20ms"));
    });

    test("a foreground bash call is the same job, waited on", () async {
      final client = FakeLlmClient([
        [bashCall("ls")],
        [finish],
      ]);
      final events = await agentOver(client).run(userMessage("go")).toList();

      expect(shell.oneShots, [false], reason: "the chat's own shell");
      expect(shell.timeouts, [BackgroundJobs.timeout]);
      final result = results(events).single;
      expect(result.output, "output");
      expect(result.jobId, isNull);
      expect(inboxes.forChat("chat-1").unheard, isEmpty);
    });
  });
}

/// A run a test drives: what it prints is pushed chunk by chunk, and it ends
/// when the test says so or is killed at its timeout.
class _ChunkedRun implements ChunkedRun, DisownableRun {
  final _done = Completer<ShellResult>();
  final _chunks = StreamController<String>();

  bool disowned = false;

  @override
  void disown() => disowned = true;

  void print(String chunk) => _chunks.add(chunk);

  void end(ShellResult result) {
    if (!_done.isCompleted) _done.complete(result);
  }

  @override
  Stream<String> get chunks => _chunks.stream;

  @override
  Future<ShellResult> get result => _done.future;

  @override
  ValueListenable<String?>? get output => null;

  @override
  Future<int?> get pid async => 1234;

  @override
  Future<void> kill() async =>
      end(const ShellResult.failed("The command was interrupted."));
}
