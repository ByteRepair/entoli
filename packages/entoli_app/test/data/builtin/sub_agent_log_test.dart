import "dart:async";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_sub_agent_log.dart";
import "package:entoli_core/agent/sub_agent.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/sub_agent_log.dart";

import "../../harness.dart";
import "builtin_fakes.dart";

void main() {
  const chatId = "chat-1";
  late AppConfig config;
  late FileSubAgentLog log;

  setUp(() {
    config = tempConfig("agent_chat_subagent_");
    log = FileSubAgentLog(config, chatId);
  });

  /// What a kill leaves behind: a reply with something in it and no `turnEnd`
  /// record closing the turn.
  Message killedHalfway(String callId, String text) => Message(
    id: callId,
    role: MessageRole.assistant,
    createdAt: DateTime.utc(2026),
    parts: [MessagePart.text(text: text)],
  );

  PromptLibrary libraryWithGeneral() => PromptLibrary([
    PromptDocument.parse(
      CompletionKind.agent,
      "general",
      "---\n---\nYou are a general agent.",
    ),
  ]);

  SubAgentRunner runnerOver(
    FakeLlmClient client, {
    ShellResult Function(String)? respond,
    LiveSubAgents? live,
    List<Message> conversation = const [],
  }) => SubAgentRunner(
    fs: const LocalFileSystem(),
    client: client,
    shell: FakeShell(respond ?? (_) => ok(""), canRunCommands: true),
    workspace: config.workspaceDir(chatId),
    projectWorkspace: config.projectWorkspaceDir(),
    model: "fake-model",
    library: libraryWithGeneral(),
    log: log,
    live: live,
    conversation: conversation,
  );

  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime.utc(2026),
    parts: [MessagePart.text(text: text)],
  );

  /// Every text the model was shown on its [call]th call.
  List<String> shown(FakeLlmClient client, int call) => [
    for (final m in client.sent[call]) m.text,
  ];

  group("a sub-agent's own transcript", () {
    test("is written under its id, the asking message before the "
        "answer", () async {
      final runner = runnerOver(
        FakeLlmClient([
          [bashCall("ls")],
          [saidOnly("all done")],
        ]),
      );

      await runner.start(id: "call-7", agent: "general", prompt: "look around");

      expect(File(config.subAgentFile(chatId, "call-7")).existsSync(), isTrue);
      final [asked, answer] = await log.read("call-7");
      expect(asked.role, MessageRole.user);
      expect(asked.plainText, "look around");
      expect(answer.id, "call-7");
      expect(answer.parts.whereType<ToolCallPart>(), hasLength(1));
      expect(answer.plainText, contains("all done"));
    });

    test("one that finished is not offered to be carried on", () async {
      final runner = runnerOver(
        FakeLlmClient([
          [saidOnly("done")],
        ]),
      );

      await runner.start(id: "call-7", agent: "general", prompt: "look around");

      expect(await log.isResumable("call-7"), isFalse);
    });

    test("one killed mid-turn is, and a missing one is not", () async {
      // What a kill leaves: records with no `turnEnd` closing them.
      await log.append(
        "call-9",
        recordsOf([killedHalfway("call-9", "halfway")]),
      );

      expect(await log.isResumable("call-9"), isTrue);
      expect(await log.isResumable("never-ran"), isFalse);
    });

    test("carrying one on adds to the transcript it already had", () async {
      await log.append(
        "call-9",
        recordsOf([killedHalfway("call-9", "halfway")]),
      );

      final runner = runnerOver(
        FakeLlmClient([
          [saidOnly("and finished")],
        ]),
      );
      final result = await runner.resume("call-9");

      expect(result.returnCode, 0);
      // Both halves. The `task` call that asked for this gets one answer, and
      // what the sub-agent said before it was interrupted is part of it —
      // reading only the deltas this run streamed answered with the second
      // half alone.
      expect(result.output, "halfway\nand finished");
      // The same message, carried on rather than a second one beside it.
      final messages = await log.read("call-9");
      expect(messages, hasLength(1));
      expect(messages.single.plainText, "halfway\nand finished");
      expect(await log.isResumable("call-9"), isFalse);
    });

    test(
      "a running one is followed record by record, numbered from disk",
      () async {
        await log.append(
          "call-9",
          recordsOf([killedHalfway("call-9", "halfway")]),
        );
        final onDisk = decodeLog(
          File(config.subAgentFile(chatId, "call-9")).readAsStringSync(),
        );
        // A fresh process, holding nothing of the run until it is carried on.
        final appends = <SubAgentAppend>[];
        log = FileSubAgentLog(
          config,
          chatId,
          feed: SubAgentFeed()..appends.listen(appends.add),
        );

        await runnerOver(
          FakeLlmClient([
            [saidOnly("and finished")],
          ]),
        ).resume("call-9");
        await Future<void>.delayed(Duration.zero);

        expect(appends.first.from, onDisk.length);
        final followed = appends.fold<List<ChatRecord>>(
          onDisk,
          (held, a) => growTranscript(held, a.from, a.records)!,
        );
        expect(replay(followed).single.plainText, "halfway\nand finished");
        expect(
          log.feed!.holds(chatId, "call-9"),
          isFalse,
          reason: "a closed run is the file's to answer for",
        );
      },
    );

    test("what it already did is put back in front of the model", () async {
      await log.append(
        "call-9",
        recordsOf([killedHalfway("call-9", "I counted three files")]),
      );

      final client = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await runnerOver(client).resume("call-9");

      final sent = client.sent.single;
      expect(sent.any((m) => m.text.contains("I counted three files")), isTrue);
    });
  });

  group("carrying one on", () {
    test("a message is the next exchange in the transcript it already "
        "has", () async {
      final client = FakeLlmClient([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      final runner = runnerOver(client);
      await runner.start(id: "s1", agent: "general", prompt: "count files");
      final result = await runner.message(
        "s1",
        "and the directories?",
        callId: "m1",
      );

      expect(result.output, "two directories");
      expect(
        shown(client, 1),
        containsAllInOrder([
          contains("count files"),
          contains("three files"),
          contains("and the directories?"),
        ]),
      );
      final messages = await log.read("s1");
      expect(messages[1].id, "s1");
      expect(messages.last.id, "m1", reason: "named for the call it answers");
      expect(messages, hasLength(4));
    });

    test("a message to an id that never ran fails, naming those that "
        "did", () async {
      final runner = runnerOver(
        FakeLlmClient([
          [saidOnly("done")],
        ]),
      );
      await runner.start(id: "s1", agent: "general", prompt: "look");

      final result = await runner.message("s9", "hello", callId: "m1");

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("No sub-agent is called s9"));
      expect(result.exceptionInfo, contains("s1"));
    });

    test("a message to a busy one waits for the answer it is giving", () async {
      final client = FakeLlmClient([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      final hold = client.holds[0] = Completer<void>();
      addTearDown(() => hold.isCompleted ? null : hold.complete());
      final runner = runnerOver(client);
      final first = runner.start(
        id: "s1",
        agent: "general",
        prompt: "count files",
        background: true,
      );
      expect((await first).output, startedInBackground("s1", "general"));
      final second = runner.message("s1", "and the directories?", callId: "m1");

      hold.complete();

      expect((await second).output, "two directories");
      expect(
        shown(client, 1),
        contains("three files"),
        reason: "asked after the first answer was in the transcript",
      );
    });
  });

  group("in the background", () {
    test("its answer is posted to the chat's inbox, and its call answered "
        "at once", () async {
      final inbox = ChatInbox();
      final runner = runnerOver(
        FakeLlmClient([
          [saidOnly("all green")],
        ]),
        live: LiveSubAgents(inbox),
      );
      final posted = inbox.posted.first;

      final result = await runner.start(
        id: "s1",
        agent: "general",
        prompt: "run the tests",
        background: true,
      );

      expect(result.output, startedInBackground("s1", "general"));
      final report = await posted as SubAgentReport;
      expect(report.agentId, "s1");
      expect(report.output, "all green");
      expect(report.failed, isFalse);
      expect(inbox.unheard, [report]);
      expect(report.notification, contains("all green"));
    });

    test("one stopped is posted with nothing to wake the chat with", () async {
      final inbox = ChatInbox();
      final live = LiveSubAgents(inbox);
      final client = FakeLlmClient([
        [saidOnly("never")],
      ])..silences.add(0);
      final runner = runnerOver(client, live: live);
      final posted = inbox.posted.first;
      final working = Completer<void>();
      void listed() {
        if (live.running.value.isNotEmpty && !working.isCompleted) {
          working.complete();
        }
      }

      live.running.addListener(listed);
      await runner.start(
        id: "s1",
        agent: "general",
        prompt: "watch the logs",
        background: true,
      );
      await working.future;
      await live.stop("s1");

      final report = await posted as SubAgentReport;
      expect(report.stopped, isTrue);
      expect(report.notification, isNull);
      expect(live.running.value, isEmpty);
    });
  });

  test("a fork opens on the parent's conversation up to its question, "
      "and keeps it in its transcript", () async {
    final client = FakeLlmClient([
      [saidOnly("looks fine")],
    ]);
    final runner = runnerOver(
      client,
      conversation: [
        said("u1", MessageRole.user, "build the app"),
        said("a1", MessageRole.assistant, "built it"),
        said("u2", MessageRole.user, "now check it"),
        said("a2", MessageRole.assistant, "forking a reviewer"),
      ],
    );

    await runner.start(
      id: "s1",
      agent: "general",
      prompt: "review the build",
      fork: true,
    );

    final texts = shown(client, 0);
    expect(
      texts,
      containsAllInOrder([
        contains("build the app"),
        contains("built it"),
        contains("now check it"),
        contains("review the build"),
      ]),
    );
    expect(texts.join(), isNot(contains("forking a reviewer")));
    expect(
      [for (final m in await log.read("s1")) m.id],
      ["u1", "a1", "u2", isNotEmpty, "s1"],
    );
  });
}
