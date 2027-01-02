import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/delegation.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/context_budget.dart";
import "package:entoli_core/agent/summarizer.dart";
import "package:entoli_core/agent/goal_reviewer.dart";
import "package:entoli_core/agent/tools/image_tool.dart";
import "package:entoli_core/agent/memory/instructions.dart";
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/agent/tools/memory_tools.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ImageGenerator;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/projection.dart" show ToolResultElision;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/cards/plan_card.dart";
import "package:entoli_core/model/file_tools.dart" show attachmentSaveToolName;
import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/model/settings/keys.dart" show SettingKeys;
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/todo.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/templates.dart" show previewChars;
import "package:entoli_core/agent/tools/bash_tool.dart" show BashTool;

import "../../fakes.dart";
import "../../harness.dart" show waitFor;
import "builtin_fakes.dart";

void main() {
  late BuiltinSession session;
  late FakeShell shell;

  setUp(() => session = BuiltinSession());

  /// Writes [text] as a chat's `PLAN.md` in [workspace].
  void writePlan(String workspace, String text) =>
      File(p.join(workspace, "PLAN.md")).writeAsStringSync(text);

  /// [approvals] answers each request in order, else commands run unasked;
  /// [saveArtifact] enables the `artifact` tool.
  BuiltinAgent agentOver(
    FakeLlmClient client, {
    ShellResult Function(String)? respond,
    List<ApprovalResponse> approvals = const [],
    List<String?>? answers,
    BuiltinOptions options = const BuiltinOptions(),
    ApproveMode approveMode = ApproveMode.never,
    PermissionClassifier? classifier,
    bool canRunCommands = true,
    Future<String> Function(
      String path,
      String entryFile, {
      String? artifactId,
    })?
    saveArtifact,
    ImageGenerator? generateImage,
    Future<String> Function(String filename, Uint8List bytes)? saveResource,
    MemorySettings memory = MemorySettings.off,
    List<InstructionFile> instructions = const [],
    MemoryStore? memoryStore,
    String? memoryChat,
    SandboxHelper? sandboxHelper,
    SteerInbox? steers,
    bool seesImages = true,
    bool seesPdfs = false,
    bool attachments = false,
    Delegation? delegation,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
    String? provider,
    GoalReader? goal,
    PlanReader? plan,
    GoalReviewer? goalReviewer,
    bool oneShot = false,
    Asked? asked,
    ContextBudget? context,
    Summarize? summarize,
    int userTailTokens = 0,
    int? toolResultsKept,
    TodoList? todosBefore,
  }) {
    final tempDir = Directory.systemTemp.createTempSync("agent-test");
    // Beside the workspaces, the way the layout keeps `chats/<id>/resources`.
    final attachmentsDir = p.join(tempDir.path, "chat-1", "resources");
    if (attachments) Directory(attachmentsDir).createSync(recursive: true);
    final testProjectWorkspace = p.join(tempDir.path, "project-workspace");
    // Nested the way the layout is: the chat's own workspace is a folder
    // inside its project's, which is the bound the nested walk stops at.
    final testWorkspace = p.join(testProjectWorkspace, "chats", "chat-1");
    Directory(testWorkspace).createSync(recursive: true);
    addTearDown(() => tempDir.deleteSync(recursive: true));
    shell = FakeShell(respond ?? (_) => ok(""), canRunCommands: canRunCommands);
    final allowed = [...approvals];
    return BuiltinAgent(
      fs: const LocalFileSystem(),
      outputLimit: outputLimit,
      provider: provider,
      session: session,
      client: client,
      shell: shell,
      workspace: testWorkspace,
      projectWorkspace: testProjectWorkspace,
      model: "fake-model",
      options: options,
      approveMode: approveMode,
      classifier: classifier,
      approve: (_) async =>
          allowed.isEmpty ? ApprovalResponse.allow : allowed.removeAt(0),
      answer: (request) async => answers ?? request.unanswered,
      saveArtifact: saveArtifact,
      generateImage: generateImage,
      saveResource: saveResource,
      memory: memory,
      instructions: instructions,
      memoryStore: memoryStore,
      memoryChat: memoryChat,
      sandboxHelper: sandboxHelper,
      steers: steers,
      seesImages: seesImages,
      seesPdfs: seesPdfs,
      attachmentsDir: attachments ? attachmentsDir : null,
      readOnlyDirs: attachments ? [attachmentsDir] : const [],
      delegation: delegation,
      context: context,
      summarize: summarize,
      userTailTokens: userTailTokens,
      toolResultsKept: toolResultsKept,
      todosBefore: todosBefore,
      goal: goal,
      plan: plan,
      goalReviewer: goalReviewer,
      oneShot: oneShot,
      asked: asked,
    );
  }

  /// A reply with no tool calls ends the turn — the native termination signal.
  final finish = saidOnly("done");

  group("the loop", () {
    test("runs the command the model asked for, in the workspace", () async {
      final client = FakeLlmClient([
        [bashCall("ls -la")],
        [finish],
      ]);
      await agentOver(client).run(userMessage("what is here?")).toList();

      expect(shell.ran, ["ls -la"]);
    });

    test("shows the model what the command produced", () async {
      final client = FakeLlmClient([
        [bashCall("cat notes.txt")],
        [finish],
      ]);
      await agentOver(
        client,
        respond: (c) {
          if (c.startsWith("cat")) {
            return ShellResult(returnCode: 2, output: "no such file");
          }
          return ok("");
        },
      ).run(userMessage("read it")).toList();

      final observation = client.sent[1].last;
      expect(observation.role, LlmRole.tool);
      expect(observation.toolCallId, "call-1");
      expect(observation.text, contains("\"returncode\": 2"));
      expect(observation.text, contains("no such file"));
    });

    group("a result too large to word in full", () {
      // 51 characters a line, so the preview's 2,000 end inside line 39 and
      // cut back to the end of line 38.
      final log = [
        for (var i = 0; i < 1000; i++)
          "line ${i.toString().padLeft(4, "0")} ${"x" * 40}\n",
      ].join();

      test("is saved whole, and the model reads its start and the path, "
          "in Claude Code's words", () async {
        final client = FakeLlmClient([
          [bashCall("make")],
          [finish],
        ]);
        final agent = agentOver(client, respond: (_) => ok(log));
        final events = await agent.run(userMessage("build it")).toList();

        final result = events.whereType<ToolResultEvent>().single.result;
        final saved = p.join(agent.workspace, ".entoli-output", "call-1.txt");
        expect(result.outputFile, saved);
        expect(File(saved).readAsStringSync(), log);
        // The log keeps the whole of it, for the chat to show.
        expect(result.output, log);

        final worded = jsonDecode(client.sent[1].last.text) as Map;
        expect(worded["returncode"], 0);
        final preview = log.substring(0, 38 * 51 + 50);
        expect(
          worded["output"],
          "<persisted-output>\n"
          "Output too large (49.8KB). Full output saved to: $saved\n\n"
          "Preview (first 2KB):\n"
          "$preview\n...\n"
          "</persisted-output>",
        );
      });

      test("is worded whole at the limit, and saved past it", () async {
        final atLimit = "y" * BashTool.outputLimit;
        final client = FakeLlmClient([
          [bashCall("one", id: "c1")],
          [bashCall("two", id: "c2")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          respond: (c) => ok(c == "one" ? atLimit : "$atLimit!"),
        ).run(userMessage("go")).toList();

        final [first, second] = [
          for (final e in events.whereType<ToolResultEvent>()) e.result,
        ];
        expect(first.outputFile, isNull);
        expect(jsonDecode(client.sent[1].last.text)["output"], atLimit);
        expect(second.outputFile, isNotNull);
        // No line break to stop at: the preview is the first 2,000 as they
        // are.
        expect(
          jsonDecode(client.sent[2].last.text)["output"],
          contains("Preview (first 2KB):\n${"y" * previewChars}\n...\n"),
        );
      });
    });

    test("the first turn is the task under two system messages", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      final agent = agentOver(client);
      await agent.run(userMessage("fix the bug")).toList();

      // Body first, this chat's directories second, so the body is one string
      // every chat shares for the on-device cache; see [turnPrompt].
      expect(client.sent.first.take(2).map((m) => m.role), [
        LlmRole.system,
        LlmRole.system,
      ]);
      expect(client.sent.first.first.text, contains("TestOS 1.0 test"));
      expect(client.sent.first.first.text, isNot(contains(agent.workspace)));
      expect(client.sent.first[1].text, contains(agent.workspace));
      expect(client.sent.first[2].text, contains("fix the bug"));
    });

    test(
      "a later turn continues the session instead of restarting it",
      () async {
        final client = FakeLlmClient([
          [finish],
          [finish],
        ]);
        final agent = agentOver(client);
        await agent.run(userMessage("first")).toList();
        await agent.run(userMessage("second")).toList();

        // Rewritten rather than added to: a second turn must not stack another
        // pair of system messages on the first.
        expect(
          client.sent.last.where((m) => m.role == LlmRole.system),
          hasLength(2),
        );
        expect(client.sent.last[1].text, contains(agent.workspace));
        expect(client.sent.last.last.text, contains("second"));
        expect(client.sent.last.map((m) => m.text).join(), contains("first"));
      },
    );

    test("what rides the second system message, and what does not", () async {
      // An @agent is this turn's: in the per-turn message, not the body,
      // which has to stay the same string for every chat.
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        delegation: UnusedDelegation(),
      ).run(userMessage("look at it"), mentions: ["explore"]).toList();

      expect(client.sent.first.first.text, isNot(contains("@explore")));
      expect(client.sent.first[1].text, contains("@explore"));
      expect(client.sent.first[1].text, contains("`task`"));

      // Workspace instructions ride the same message, in a section of theirs.
      final instructed = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        instructed,
        instructions: const [
          InstructionFile(
            path: "/ws/AGENTS.md",
            kind: InstructionKind.project,
            content: "project rules",
          ),
        ],
      ).run(userMessage("hi")).toList();

      expect(
        instructed.sent.first.first.text,
        isNot(contains("project rules")),
      );
      expect(instructed.sent.first[1].text, contains("project rules"));
      expect(instructed.sent.first[1].text, contains("Workspace instructions"));

      final plain = FakeLlmClient([
        [finish],
      ]);
      await agentOver(plain).run(userMessage("hi")).toList();
      expect(
        plain.sent.first[1].text,
        isNot(contains("Workspace instructions")),
      );
    });
  });

  group("finishing", () {
    test(
      "a reply with no tool calls ends the turn, and is what the user sees",
      () async {
        final client = FakeLlmClient([
          [saidOnly("The answer is 42.")],
        ]);
        final events = await agentOver(
          client,
        ).run(userMessage("what is the answer?")).toList();

        expect(events.whereType<TextDelta>().map((e) => e.text), [
          "The answer is 42.",
        ]);
        expect(events.last, isA<DoneEvent>());
        expect(events.whereType<ErrorEvent>(), isEmpty);
        expect(client.sent, hasLength(1));
      },
    );
  });

  group("steering", () {
    test(
      "a say waiting at a step boundary is read after the results",
      () async {
        final steers = SteerInbox()..offer(userMessage("use the other file"));
        final client = FakeLlmClient([
          [bashCall("ls")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          steers: steers,
        ).run(userMessage("hi")).toList();

        expect(events.whereType<SteerEvent>().map((e) => e.message.plainText), [
          "use the other file",
        ]);
        // Not before the first call: the prompt had only just gone.
        expect(
          client.sent[0].where((m) => m.text.contains("other file")),
          isEmpty,
        );
        final second = client.sent[1];
        expect(second[second.length - 2].role, LlmRole.tool);
        expect(second.last.role, LlmRole.user);
        expect(second.last.text, contains("use the other file"));
      },
    );

    test("a turn that runs no tools leaves what was said unread", () async {
      final steers = SteerInbox()..offer(userMessage("later"));
      final client = FakeLlmClient([
        [finish],
      ]);
      final events = await agentOver(
        client,
        steers: steers,
      ).run(userMessage("hi")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
      expect(steers.close().map((m) => m.plainText), ["later"]);
    });

    test(
      "a steer read now cuts a reply still being written and keeps what it said",
      () async {
        final steers = SteerInbox()..offer(userMessage("use the other file"));
        final client = FakeLlmClient([
          [const LlmTextChunk("Looking at the file.")],
          [saidOnly("done")],
        ])..keepsTalking.add(0);
        final agent = agentOver(client, steers: steers);
        final events = <AgentEvent>[];
        final done = agent.run(userMessage("hi")).forEach(events.add);

        await waitFor(
          () => events.whereType<TextDelta>().isNotEmpty,
          what: "the reply to start",
        );
        expect(steers.preempt(), isTrue);
        await done;

        expect(
          events.whereType<TextDelta>().map((e) => e.text),
          contains("Looking at the file."),
        );
        expect(events.whereType<SteerEvent>().map((e) => e.message.plainText), [
          "use the other file",
        ]);
        expect(events.whereType<ErrorEvent>(), isEmpty);
        expect(client.dropped, 1);
        expect(client.sent, hasLength(2));
        expect(client.sent[1].last.role, LlmRole.user);
        expect(client.sent[1].last.text, contains("use the other file"));
      },
    );

    test(
      "a steer read now drops a model call that has sent nothing yet",
      () async {
        final steers = SteerInbox()..offer(userMessage("do something else"));
        final client = FakeLlmClient([
          <LlmChunk>[],
          [finish],
        ])..silences.add(0);
        final agent = agentOver(client, steers: steers);
        final events = <AgentEvent>[];
        final done = agent.run(userMessage("hi")).forEach(events.add);

        await waitFor(() => client.sent.isNotEmpty, what: "the model call");
        expect(steers.preempt(), isTrue);
        await done;

        expect(events.whereType<SteerEvent>(), hasLength(1));
        expect(events.whereType<ErrorEvent>(), isEmpty);
        expect(client.dropped, 1);
        expect(client.sent, hasLength(2));
      },
    );

    test(
      "the calls left in a message a steer read now cuts are not executed",
      () async {
        final steers = SteerInbox();
        final client = FakeLlmClient([
          [
            LlmCompletion(
              message: const LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  LlmToolCall(
                    id: "c1",
                    name: "bash",
                    argumentsJson: '{"command":"first"}',
                  ),
                  LlmToolCall(
                    id: "c2",
                    name: "bash",
                    argumentsJson: '{"command":"second"}',
                  ),
                ],
              ),
            ),
          ],
          [finish],
        ]);
        final agent = agentOver(client, steers: steers);
        shell.hang.add("first");
        final events = <AgentEvent>[];
        final done = agent.run(userMessage("hi")).forEach(events.add);

        await waitFor(() => shell.ran.isNotEmpty, what: "the first command");
        steers.offer(userMessage("do something else"));
        expect(steers.preempt(), isTrue);
        shell.finishHung(ok(""));
        await done;

        expect(shell.ran, ["first"], reason: "the second never started");
        expect(
          events.whereType<ToolResultEvent>().map(
            (e) => "${e.result.callId}:${e.result.exceptionInfo}",
          ),
          contains("c2:This command was not executed."),
        );
        expect(events.whereType<SteerEvent>(), hasLength(1));
        expect(client.sent, hasLength(2));
        expect(client.sent[1].last.text, contains("do something else"));
      },
    );

    test("a steer read now is refused once the turn is over", () {
      final inbox = SteerInbox();
      expect(inbox.preempt(), isTrue);
      inbox.close();
      expect(inbox.preempt(), isFalse);
    });
  });

  group("what the UI is told", () {
    test("text and thinking arrive as their own events", () async {
      final client = FakeLlmClient([
        [
          const LlmReasoningChunk("weighing it up"),
          const LlmTextChunk("Looking now."),
          saidOnly("Looking now."),
        ],
      ]);
      final events = await agentOver(client).run(userMessage("hi")).toList();

      expect(events.whereType<ReasoningDelta>().map((e) => e.text), [
        "weighing it up",
      ]);
      expect(events.whereType<TextDelta>().map((e) => e.text), [
        "Looking now.",
      ]);
      // Closed when the reply started, so the label can say how long it took.
      expect(events.whereType<ReasoningEnd>(), hasLength(1));
      expect(events.whereType<ReasoningEnd>().single.duration, isNotNull);
    });

    // The block goes back to Anthropic signed, so it is closed holding the
    // signature.
    test("a signed thinking block is closed with its signature", () async {
      final client = FakeLlmClient([
        [
          const LlmReasoningChunk("weighing it up"),
          const LlmReasoningSignature("sig-abc"),
          const LlmTextChunk("Looking now."),
          saidOnly("Looking now."),
        ],
      ]);
      final events = await agentOver(client).run(userMessage("hi")).toList();

      expect(events.whereType<ReasoningEnd>().single.signature, "sig-abc");
    });

    test(
      "a provider that reports the signature only at the end still keeps it",
      () async {
        final client = FakeLlmClient([
          [
            const LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                reasoning: "all of it at once",
                reasoningSignature: "sig-late",
                text: "done",
              ),
            ),
          ],
        ]);
        final events = await agentOver(client).run(userMessage("hi")).toList();

        expect(events.whereType<ReasoningEnd>().single.signature, "sig-late");
      },
    );

    // Each is a message the provider has to be handed back whole, so the parts
    // of one have to be told apart from the parts of the next.
    test("every step opens a response of its own", () async {
      final client = FakeLlmClient([
        [bashCall("pwd")],
        [finish],
      ]);
      final events = await agentOver(
        client,
      ).run(userMessage("where am I?")).toList();

      final ids = events.whereType<ResponseStart>().map((e) => e.id).toList();
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(2));
    });

    // The OpenAI shape reports the thinking on the completion as well as
    // streaming it.
    test(
      "thinking that streamed is not closed again by the completion",
      () async {
        final client = FakeLlmClient([
          [
            const LlmReasoningChunk("weighing it up"),
            const LlmTextChunk("Looking now."),
            const LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                reasoning: "weighing it up",
                text: "Looking now.",
              ),
            ),
          ],
        ]);
        final events = await agentOver(client).run(userMessage("hi")).toList();

        expect(events.whereType<ReasoningEnd>(), hasLength(1));
        expect(events.whereType<ReasoningEnd>().single.duration, isNotNull);
      },
    );

    test("thinking reported only at the end still fills the block", () async {
      final client = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              reasoning: "all of it at once",
              text: "done",
            ),
          ),
        ],
      ]);
      final events = await agentOver(client).run(userMessage("hi")).toList();

      expect(events.whereType<ReasoningEnd>().single.text, "all of it at once");
    });

    test("a call and its result are reported as a pair", () async {
      final client = FakeLlmClient([
        [bashCall("pwd")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        respond: (c) {
          if (c == "pwd") return ok("/tmp/workspace\n");
          return ok("");
        },
      ).run(userMessage("hi")).toList();

      final call = events.whereType<ToolCallEvent>().first.call;
      expect(call.name, "bash");
      expect(call.argumentsText, "pwd");
      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.callId, call.id);
      expect(result.output, "/tmp/workspace\n");
    });
  });

  group("approvals", () {
    test("the approval modes ask, or run unasked", () async {
      final ask = FakeLlmClient([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      final askEvents = await agentOver(
        ask,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow, ApprovalResponse.allow],
      ).run(userMessage("clean up")).toList();

      expect(
        askEvents.whereType<ApprovalRequestEvent>().first.approval.toolName,
        "bash",
      );
      expect(shell.ran, contains("rm -rf build"));

      final never = FakeLlmClient([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      final neverEvents = await agentOver(
        never,
      ).run(userMessage("clean up")).toList();

      expect(
        neverEvents.whereType<ApprovalRequestEvent>(),
        isEmpty,
        reason: "nothing is asked when the chat runs without asking",
      );
      expect(shell.ran, contains("rm -rf build"));
    });

    // The banner asks about the command, not `bash`, so the wording travels
    // with the approval; dug back out of the JSON by whoever draws it, it is a
    // guess at which key this tool used.
    test("the approval says what the call actually does", () async {
      final client = FakeLlmClient([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow, ApprovalResponse.allow],
      ).run(userMessage("clean up")).toList();

      final approval = events.whereType<ApprovalRequestEvent>().first.approval;
      expect(approval.argumentsText, "rm -rf build");
    });

    test("a denied command is not run, and the model is told why", () async {
      final client = FakeLlmClient([
        [bashCall("rm -rf /")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.deny, ApprovalResponse.allow],
      ).run(userMessage("clean up")).toList();

      expect(shell.ran, isNot(contains("rm -rf /")));
      expect(client.sent[1].last.text, contains("denied"));
    });

    test(
      "a command behind an approval banner runs whatever it parses to",
      () async {
        // The banner is the decision, however the run reaches it: a parse must
        // not veto what a person approved. In ask mode every command has one.
        final client = FakeLlmClient([
          [bashCall(r'echo "unclosed')],
          [finish],
        ]);
        await agentOver(
          client,
          sandboxHelper: _StubSandboxHelper(),
          approveMode: ApproveMode.ask,
          approvals: [ApprovalResponse.allow, ApprovalResponse.allow],
        ).run(userMessage("go")).toList();

        expect(
          shell.ran,
          hasLength(1),
          reason: "the parse does not override an approval the user made",
        );
      },
    );
  });

  group("asking the user", () {
    final oneQuestion = {
      "questions": [
        {
          "question": "Which database?",
          "options": [
            {"label": "Postgres"},
            {"label": "SQLite"},
          ],
        },
      ],
    };

    test("the turn waits for the answer and hands it to the model", () async {
      final client = FakeLlmClient([
        [askCall(oneQuestion)],
        [finish],
      ]);
      final events = await agentOver(
        client,
        answers: ["Postgres"],
      ).run(userMessage("set up storage")).toList();

      final request = events.whereType<QuestionRequestEvent>().single.request;
      expect(request.id, "ask-1");
      expect(request.questions.single.options.map((o) => o.label), [
        "Postgres",
        "SQLite",
      ]);

      final answer = client.sent[1].firstWhere((m) => m.toolCallId == "ask-1");
      expect(answer.role, LlmRole.tool);
      expect(answer.text, contains("Postgres"));
      expect(answer.text, contains("Which database?"));
    });

    test("the call and its answer are a pair the conversation keeps", () async {
      final client = FakeLlmClient([
        [askCall(oneQuestion)],
        [finish],
      ]);
      final events = await agentOver(
        client,
        answers: ["SQLite"],
      ).run(userMessage("set up storage")).toList();

      final call = events.whereType<ToolCallEvent>().first.call;
      expect(call.name, askToolName);
      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.callId, call.id);
      expect(askAnswersFrom(result.output), ["SQLite"]);
    });

    test("nothing picked is reported rather than left out", () async {
      final client = FakeLlmClient([
        [askCall(oneQuestion)],
        [finish],
      ]);
      await agentOver(client).run(userMessage("set up storage")).toList();

      final answer = client.sent[1].firstWhere((m) => m.toolCallId == "ask-1");
      expect(answer.text, contains("Which database?"));
      expect(answer.text, contains("answered nothing"));
    });

    test(
      "a call with nothing askable in it is rejected, not put on screen",
      () async {
        final client = FakeLlmClient([
          [
            askCall({"question": "Which one?"}),
          ],
          [finish],
        ]);
        final events = await agentOver(client).run(userMessage("hi")).toList();

        expect(events.whereType<QuestionRequestEvent>(), isEmpty);
        expect(
          session.messages.firstWhere((m) => m.toolCallId == "ask-1").text,
          contains("needs at least one option"),
        );
      },
    );

    test("asking is offered even where nothing can be run", () async {
      final client = FakeLlmClient([
        [saidOnly("nothing to run")],
      ]);
      await agentOver(
        client,
        canRunCommands: false,
      ).run(userMessage("hi")).toList();

      // File tools are always offered; bash is dropped without a shell, and
      // ask_user is still there.
      final tools = client.calls.single.tools.map((t) => t.name).toSet();
      expect(tools, containsAll([askToolName, "read", "write", "edit"]));
      expect(tools, isNot(contains("bash")));
      expect(client.sent.first.first.text, contains(askToolName));
    });
  });

  group("limits and failures", () {
    test("a turn that never finishes stops at the step limit", () async {
      final client = FakeLlmClient(List.filled(3, [bashCall("sleep 1")]));
      final events = await agentOver(
        client,
        options: const BuiltinOptions(stepLimit: 3),
      ).run(userMessage("hi")).toList();

      expect(client.sent, hasLength(3));
      expect(events.whereType<StepLimitEvent>().single.limit, 3);
    });

    test("a turn with no step limit runs until the model stops", () async {
      final client = FakeLlmClient([
        [bashCall("echo 1")],
        [bashCall("echo 2")],
        [bashCall("echo 3")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        options: const BuiltinOptions(stepLimit: SettingKeys.turnMaxStepsOff),
      ).run(userMessage("hi")).toList();

      expect(client.sent, hasLength(4));
      expect(events.whereType<StepLimitEvent>(), isEmpty);
      expect(events.last, isA<DoneEvent>());
    });

    test("a retryable failure is announced and then tried again", () async {
      final client =
          FakeLlmClient([
              [],
              [finish],
            ])
            ..failures[0] = const LlmException(
              "rate limited",
              statusCode: 429,
              retryable: true,
            );
      final events = await agentOver(
        client,
        options: const BuiltinOptions(retryBackoff: Duration.zero),
      ).run(userMessage("hi")).toList();

      expect(events.whereType<RetryEvent>().single.attempt, 1);
      expect(events.whereType<ErrorEvent>(), isEmpty);
    });

    test("a rejected key is reported rather than retried", () async {
      final client = FakeLlmClient([[]])
        ..failures[0] = const LlmException("bad key", statusCode: 401);
      final events = await agentOver(client).run(userMessage("hi")).toList();

      expect(client.sent, hasLength(1));
      expect(
        events.whereType<ErrorEvent>().single.message,
        contains("bad key"),
      );
      expect(events.last, isA<DoneEvent>());
    });

    test("giving up says so once the attempts are used", () async {
      final client = FakeLlmClient([[], [], []]);
      for (var i = 0; i < 3; i++) {
        client.failures[i] = const LlmException(
          "busy",
          statusCode: 503,
          retryable: true,
        );
      }
      final events = await agentOver(
        client,
        options: const BuiltinOptions(
          maxAttempts: 3,
          retryBackoff: Duration.zero,
        ),
      ).run(userMessage("hi")).toList();

      expect(client.sent, hasLength(3));
      expect(events.whereType<RetryEvent>(), hasLength(2));
      expect(events.whereType<ErrorEvent>().single.message, contains("busy"));
    });

    test(
      "the parent's options spend one attempt: the controller retries",
      () async {
        final client = FakeLlmClient([[], []]);
        client.failures[0] = const LlmException(
          "busy",
          statusCode: 503,
          retryable: true,
        );
        final events = await agentOver(
          client,
          options: const BuiltinOptions().copyWith(maxAttempts: 1),
        ).run(userMessage("hi")).toList();

        expect(client.sent, hasLength(1));
        expect(events.whereType<RetryEvent>(), isEmpty);
        final error = events.whereType<ErrorEvent>().single;
        expect(error.message, contains("busy"));
        expect(error.retryable, isTrue);
      },
    );

    test("the error carries whether the failure was retryable", () async {
      final retryable = FakeLlmClient([[], []])
        ..failures[0] = const LlmException(
          "stream died mid-reply",
          retryable: true,
        )
        ..failures[1] = const LlmException(
          "stream died mid-reply",
          retryable: true,
        );
      final events = await agentOver(
        retryable,
        options: const BuiltinOptions(
          maxAttempts: 2,
          retryBackoff: Duration.zero,
        ),
      ).run(userMessage("hi")).toList();
      expect(events.whereType<ErrorEvent>().single.retryable, isTrue);

      final rejected = FakeLlmClient([[]])
        ..failures[0] = const LlmException("bad key", statusCode: 401);
      final rejectedEvents = await agentOver(
        rejected,
      ).run(userMessage("hi")).toList();
      expect(rejectedEvents.whereType<ErrorEvent>().single.retryable, isFalse);
    });
  });

  group("every call is answered", () {
    for (final (what, name, arguments, answer) in [
      (
        "a tool that does not exist",
        "python",
        "{}",
        "no tool called 'python'. The tools you have are `read`",
      ),
      (
        "arguments that are not the ones the tool takes",
        "bash",
        "{oops",
        "was missing",
      ),
      // No sub-agent runner: `task` is not offered, so it is unknown here.
      (
        "a tool that is not offered",
        "task",
        '{"agent": "general", "prompt": "go"}',
        "no tool called 'task'",
      ),
    ]) {
      test(what, () async {
        final client = FakeLlmClient([
          [
            LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  LlmToolCall(id: "x", name: name, argumentsJson: arguments),
                ],
              ),
            ),
          ],
          [finish],
        ]);
        final events = await agentOver(client).run(userMessage("hi")).toList();

        expect(
          events.whereType<ToolResultEvent>().single.result.exceptionInfo,
          contains(answer),
        );
        expect(
          session.messages.firstWhere((m) => m.toolCallId == "x").text,
          contains(answer),
        );
      });
    }
  });

  group("stopping", () {
    test("cancel kills the running command and ends the turn", () async {
      final client = FakeLlmClient([
        [bashCall("npm install")],
        [finish],
      ]);
      final agent = agentOver(client);
      shell.hang.add("npm install");
      final events = <AgentEvent>[];
      final done = agent.run(userMessage("hi")).forEach(events.add);

      // Aimed at a command that is running, not at a scheduling turn's guess.
      await waitFor(() => shell.ran.isNotEmpty, what: "the command to start");
      await agent.cancel();
      await done;

      expect(shell.killed, ["npm install"]);
      expect(client.sent, hasLength(1));
      expect(events.last, isA<DoneEvent>());
    });

    test("cancel drops a model call that has sent nothing yet", () async {
      final client = FakeLlmClient([])..silences.add(0);
      final agent = agentOver(client);
      final events = <AgentEvent>[];
      final done = agent.run(userMessage("hi")).forEach(events.add);

      await waitFor(() => client.sent.isNotEmpty, what: "the model call");
      await agent.cancel();
      await done;

      expect(client.dropped, 1);
      expect(events.last, isA<DoneEvent>());
    });

    // A call the stop beat did not run; unreported, a reload can only guess
    // "may or may not have run", and the live session would disagree.
    test(
      "a call the stop beat is reported rather than left to a guess",
      () async {
        final client = FakeLlmClient([
          [
            LlmCompletion(
              message: const LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  LlmToolCall(
                    id: "c1",
                    name: "bash",
                    argumentsJson: '{"command":"first"}',
                  ),
                  LlmToolCall(
                    id: "c2",
                    name: "bash",
                    argumentsJson: '{"command":"second"}',
                  ),
                ],
              ),
            ),
          ],
        ]);
        late BuiltinAgent agent;
        final events = <AgentEvent>[];
        final done = (agent = agentOver(
          client,
          respond: (command) {
            if (command == "first") unawaited(agent.cancel());
            return ok("");
          },
        )).run(userMessage("do both")).forEach(events.add);
        await done;

        final answered = events.whereType<ToolResultEvent>().toList();
        expect(answered.map((e) => e.result.callId), ["c1", "c2"]);
        expect(answered.last.result.exceptionInfo, contains("not executed"));
        // Paired with its call, or the projection has nothing to hang it on and
        // the model is never told the call went unrun.
        expect(events.whereType<ToolCallEvent>().map((e) => e.call.id), [
          "c1",
          "c2",
        ]);
      },
    );
  });

  group("a goal", () {
    List<GoalEvent> moved(List<AgentEvent> events) =>
        events.whereType<GoalEvent>().toList();

    test("a stop short of the goal is sent back with the reviewer's reason, "
        "until the reviewer finds it met", () async {
      final client = FakeLlmClient([
        [saidOnly("All done.")],
        [bashCall("flutter test")],
        [saidOnly("The tests pass.")],
      ]);
      final goal = FakeGoal(const ChatGoal(objective: "tests pass"));
      final reviewer = FakeGoalReviewer([
        const GoalVerdict(
          GoalVerdictKind.carryOn,
          "Nothing was run.",
          next: "Run the tests.",
        ),
        const GoalVerdict(GoalVerdictKind.met, "The test run passed."),
      ]);

      final events = await agentOver(
        client,
        goal: goal.read,
        goalReviewer: reviewer,
      ).run(userMessage("/goal tests pass")).toList();

      final nudge = events.whereType<SteerEvent>().single.message.plainText;
      expect(isSystemNotification(nudge), isTrue);
      expect(nudge, contains("tests pass"));
      expect(nudge, contains("Nothing was run."));
      expect(nudge, contains("Next step: Run the tests."));
      expect(client.sent, hasLength(3));
      // The reviewer read each stop, the reply that stopped included.
      expect(reviewer.read, hasLength(2));
      expect(reviewer.read.first.last.text, "All done.");
      // Sending back moves nothing; met is said, for the room to log.
      final met = moved(events).single;
      expect(met.change, GoalChange.met);
      expect(met.objective, "tests pass");
      expect(met.reason, "The test run passed.");
    });

    test("the step limit is what bounds the send-backs, and leaves the "
        "goal set", () async {
      final client = FakeLlmClient([
        [saidOnly("First go.")],
        [saidOnly("Second go.")],
      ]);
      final reviewer = FakeGoalReviewer([
        const GoalVerdict(GoalVerdictKind.carryOn, "Not yet."),
      ]);

      final events = await agentOver(
        client,
        options: const BuiltinOptions(stepLimit: 2),
        goal: FakeGoal(const ChatGoal(objective: "ship")).read,
        goalReviewer: reviewer,
      ).run(userMessage("go")).toList();

      // Sent back once; the last step's stop is never reviewed.
      expect(reviewer.read, hasLength(1));
      expect(client.sent, hasLength(2));
      expect(moved(events), isEmpty);
    });

    test("blocked ends the turn and says why", () async {
      final client = FakeLlmClient([
        [saidOnly("I need the API key.")],
      ]);
      final reviewer = FakeGoalReviewer([
        const GoalVerdict(GoalVerdictKind.blocked, "Needs the user's key."),
      ]);

      final events = await agentOver(
        client,
        goal: FakeGoal(const ChatGoal(objective: "deploy")).read,
        goalReviewer: reviewer,
      ).run(userMessage("go")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
      final blocked = moved(events).single;
      expect(blocked.change, GoalChange.blocked);
      expect(blocked.reason, "Needs the user's key.");
    });

    test("stopping again and again without acting pauses it", () async {
      final client = FakeLlmClient([
        for (var i = 0; i < maxGoalStalls; i++) [saidOnly("Working on it.")],
      ]);
      final reviewer = FakeGoalReviewer([
        for (var i = 0; i < maxGoalStalls; i++)
          const GoalVerdict(GoalVerdictKind.carryOn, "Nothing done."),
      ]);

      final events = await agentOver(
        client,
        goal: FakeGoal(const ChatGoal(objective: "ship")).read,
        goalReviewer: reviewer,
      ).run(userMessage("go")).toList();

      // Sent back twice; the third stall pauses rather than sending back.
      expect(events.whereType<SteerEvent>(), hasLength(maxGoalStalls - 1));
      expect(client.sent, hasLength(maxGoalStalls));
      final paused = moved(events).single;
      expect(paused.change, GoalChange.paused);
      expect(paused.reason, startsWith("The agent stopped"));
    });

    test("a paused goal, or a review with no verdict, ends the turn as "
        "a stop always did", () async {
      for (final (standing, verdicts) in [
        (
          const ChatGoal(objective: "ship", status: GoalStatus.paused),
          [const GoalVerdict(GoalVerdictKind.carryOn, "Not yet.")],
        ),
        (const ChatGoal(objective: "ship"), <GoalVerdict?>[null]),
      ]) {
        final client = FakeLlmClient([
          [saidOnly("Done.")],
        ]);
        final events = await agentOver(
          client,
          goal: FakeGoal(standing).read,
          goalReviewer: FakeGoalReviewer(verdicts),
        ).run(userMessage("go")).toList();

        expect(events.whereType<SteerEvent>(), isEmpty);
        expect(moved(events), isEmpty);
        expect(client.sent, hasLength(1));
      }
    });

    test(
      "a goal cleared or paused while the reviewer reads is not sent back",
      () async {
        for (final left in [
          null,
          const ChatGoal(objective: "ship", status: GoalStatus.paused),
        ]) {
          final client = FakeLlmClient([
            [saidOnly("Done.")],
          ]);
          final goal = FakeGoal(const ChatGoal(objective: "ship"));
          final reviewer = FakeGoalReviewer([
            const GoalVerdict(GoalVerdictKind.carryOn, "Not yet."),
          ], whileReading: () => goal.goal = left);

          final events = await agentOver(
            client,
            goal: goal.read,
            goalReviewer: reviewer,
          ).run(userMessage("go")).toList();

          expect(events.whereType<SteerEvent>(), isEmpty);
          expect(moved(events), isEmpty);
        }
      },
    );
  });

  group("with no shell to run anything", () {
    test("the model is not offered a tool it could never use", () async {
      final client = FakeLlmClient([
        [saidOnly("There is nothing I can run here.")],
      ]);
      await agentOver(
        client,
        canRunCommands: false,
      ).run(userMessage("hi")).toList();

      expect(client.sent.first.first.text, contains("no shell"));
      // The second system message names the workspace with no shell too.
      final turn = client.sent.first[1].text;
      expect(turn, contains("Your files are in this conversation's own"));
      expect(turn, contains(p.join("chats", "chat-1")));
    });
  });

  group("a session that missed the conversation", () {
    test("carries on from what it was given", () async {
      session.replaceWith(const [
        LlmMessage(role: LlmRole.user, text: "what is 2+2?"),
        LlmMessage(role: LlmRole.assistant, text: "four"),
      ]);
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(client).run(userMessage("and 3+3?")).toList();

      expect(client.sent.first.first.role, LlmRole.system);
      expect(
        client.sent.first.map((m) => m.text).join(),
        contains("what is 2+2?"),
      );
      expect(client.sent.first.last.text, contains("and 3+3?"));
    });
  });

  group("carrying on an interrupted turn", () {
    test("says what happened and runs the loop again", () async {
      session.replaceWith(const [
        LlmMessage(role: LlmRole.user, text: "build it"),
        LlmMessage(
          role: LlmRole.assistant,
          toolCalls: [
            LlmToolCall(
              id: "c1",
              name: "bash",
              argumentsJson: '{"command":"make"}',
            ),
          ],
        ),
        LlmMessage(role: LlmRole.tool, toolCallId: "c1", text: "interrupted"),
      ]);
      final client = FakeLlmClient([
        [finish],
      ]);
      final events = await agentOver(client).resume().toList();

      expect(client.sent.single.last.role, LlmRole.user);
      expect(
        client.sent.single.last.text,
        contains("interrupted before it finished"),
      );
      expect(events.last, isA<DoneEvent>());
    });

    test("an @agent with no task to hand it to is not promised one", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
      ).run(userMessage("look at it"), mentions: ["explore"]).toList();

      expect(
        client.sent.first.map((m) => m.text).join(),
        isNot(contains("@explore")),
      );
    });

    test(
      "the system prompt is rewritten, so an @agent carries on too",
      () async {
        session.replaceWith(const [
          LlmMessage(role: LlmRole.system, text: "stale"),
          LlmMessage(role: LlmRole.user, text: "research it"),
          LlmMessage(role: LlmRole.assistant, text: "part way"),
        ]);
        final client = FakeLlmClient([
          [finish],
        ]);
        await agentOver(
          client,
          delegation: UnusedDelegation(),
        ).resume(mentions: ["explore"]).toList();

        expect(client.sent.single.first.role, LlmRole.system);
        expect(client.sent.single[1].text, contains("@explore"));
        expect(
          client.sent.single.map((m) => m.text).join(),
          isNot(contains("stale")),
        );
      },
    );

    // Killed before the model was ever called: the question is still the last
    // thing said, and there is nothing yet to carry on from.
    test("a turn that never got started is just asked again", () async {
      session.replaceWith(const [
        LlmMessage(role: LlmRole.user, text: "what is 2+2?"),
      ]);
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(client).resume().toList();

      expect(client.sent.single.last.text, "what is 2+2?");
    });
  });

  group("images", () {
    final cat = LlmAttachment(
      filename: "image-0.png",
      mimeType: "image/png",
      bytes: Uint8List(3),
    );
    Future<String> saveTo(
      List<String> saved,
      String filename,
      Uint8List _,
    ) async {
      saved.add(filename);
      return "res-$filename";
    }

    test("the tool is offered only with an image model behind it", () async {
      final client = FakeLlmClient([
        [finish],
        [finish],
      ]);
      await agentOver(client).run(userMessage("hi")).toList();
      await agentOver(
        client,
        generateImage: (_, {references = const []}) async => [cat],
        saveResource: (_, _) async => "r",
      ).run(userMessage("hi")).toList();

      bool offered(int call) => client.calls[call].tools.any(
        (t) => t.name == imageGenerationToolName,
      );
      expect(offered(0), isFalse);
      expect(offered(1), isTrue);
    });

    test("a generated image is saved and recorded on the reply", () async {
      final saved = <String>[];
      final client = FakeLlmClient([
        [
          fileCall(imageGenerationToolName, {"prompt": "a cat"}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        generateImage: (prompt, {references = const []}) async =>
            prompt == "a cat" ? [cat] : [],
        saveResource: (f, b) => saveTo(saved, f, b),
      ).run(userMessage("draw a cat")).toList();

      expect(saved, ["image-0.png"]);
      final part = events.whereType<ImageEvent>().single.part;
      expect(part.resource, "res-image-0.png");
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, 0);
    });

    test(
      "an image model that fails any way fails the call, not the turn",
      () async {
        final client = FakeLlmClient([
          [
            fileCall(imageGenerationToolName, {"prompt": "a cat"}),
          ],
          [finish],
        ]);
        final events = await agentOver(
          client,
          generateImage: (_, {references = const []}) async =>
              throw const FormatException("not JSON"),
          saveResource: (_, _) async => "r",
        ).run(userMessage("draw a cat")).toList();

        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, isNot(0));
        expect(result.exceptionInfo, contains("not JSON"));
        expect(client.calls, hasLength(2));
      },
    );

    group("a reference", () {
      final png = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, //
      ]);

      /// Runs one `image_generation` call with [references], the workspace
      /// seeded by [seed]; answers the call's result and what the model got.
      Future<(ToolResult, List<LlmAttachment>?)> generate(
        Object references, {
        void Function(String workspace)? seed,
      }) async {
        List<LlmAttachment>? got;
        final client = FakeLlmClient([
          [
            fileCall(imageGenerationToolName, {
              "prompt": "a hat on it",
              "references": references,
            }),
          ],
          [finish],
        ]);
        final agent = agentOver(
          client,
          generateImage: (_, {references = const []}) async {
            got = references;
            return [cat];
          },
          saveResource: (_, _) async => "r",
        );
        seed?.call(agent.workspace);
        final events = await agent.run(userMessage("hat")).toList();
        expect(client.calls, hasLength(2));
        return (events.whereType<ToolResultEvent>().single.result, got);
      }

      test("in the workspace reaches the image model as itself", () async {
        final (result, got) = await generate([
          "cat.png",
        ], seed: (ws) => File(p.join(ws, "cat.png")).writeAsBytesSync(png));
        expect(result.returnCode, 0);
        expect(got!.single.bytes, png);
        expect(got.single.mimeType, "image/png");
        expect(got.single.filename, "cat.png");
      });

      test("left out sends none", () async {
        final (result, got) = await generate(const []);
        expect(result.returnCode, 0);
        expect(got, isEmpty);
      });

      for (final (name, path, reason) in [
        ("missing", "gone.png", "File not found: gone.png"),
        ("not an image", "notes.txt", "notes.txt is not a PNG"),
        ("outside the workspaces", "/etc/hosts", "outside the workspaces"),
        ("a folder", "pics", "pics is a folder"),
      ]) {
        test("$name fails the call before the image model", () async {
          final (result, got) = await generate(
            [path],
            seed: (ws) {
              File(p.join(ws, "notes.txt")).writeAsStringSync("hello");
              Directory(p.join(ws, "pics")).createSync();
            },
          );
          expect(result.returnCode, isNot(0));
          expect(result.exceptionInfo, contains(reason));
          expect(got, isNull);
        });
      }

      test("not given as a list is refused, not dropped", () async {
        final (result, got) = await generate("cat.png");
        expect(result.returnCode, isNot(0));
        expect(got, isNull);
      });

      test("more than gpt-image takes are refused", () async {
        final (result, got) = await generate([
          for (var i = 0; i < 17; i++) "cat$i.png",
        ]);
        expect(result.returnCode, isNot(0));
        expect(got, isNull);
      });

      test("over the budget together fail the call", () async {
        final big = Uint8List(8 * 1000 * 1000)..setRange(0, png.length, png);
        final (result, got) = await generate(
          ["a.png", "b.png"],
          seed: (ws) {
            File(p.join(ws, "a.png")).writeAsBytesSync(big);
            File(p.join(ws, "b.png")).writeAsBytesSync(big);
          },
        );
        expect(result.returnCode, isNot(0));
        expect(result.exceptionInfo, contains("b.png"));
        expect(got, isNull);
      });
    });

    test("an image the chat model answers with is recorded too", () async {
      final saved = <String>[];
      final client = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              text: "here",
              attachments: [cat],
            ),
          ),
        ],
      ]);
      final events = await agentOver(
        client,
        saveResource: (f, b) => saveTo(saved, f, b),
      ).run(userMessage("draw a cat")).toList();

      expect(saved, ["image-0.png"]);
      expect(events.whereType<ImageEvent>(), hasLength(1));
    });
  });

  group("artifacts", () {
    Future<String> Function(String, String, {String? artifactId}) saveAndRecord(
      List<({String path, String? entryFile, String? artifactId})> saved,
    ) => (path, entryFile, {artifactId}) async {
      saved.add((path: path, entryFile: entryFile, artifactId: artifactId));
      return "art-${saved.length}";
    };

    test("publishes a workspace path and yields an ArtifactEvent", () async {
      final saved = <({String path, String? entryFile, String? artifactId})>[];
      final client = FakeLlmClient([
        [artifactCall("report/index.html", title: "Demo")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        saveArtifact: saveAndRecord(saved),
      ).run(userMessage("show me a demo")).toList();

      expect(saved, hasLength(1));
      expect(saved.first.path, "report/index.html");
      expect(saved.first.entryFile, "index.html");

      final artifactEvent = events.whereType<ArtifactEvent>().single;
      expect(artifactEvent.title, "Demo");
      expect(artifactEvent.entryFile, "index.html");
      expect(artifactEvent.artifactId, "art-1");

      expect(events.whereType<ToolCallEvent>(), hasLength(1));
      expect(events.whereType<ToolResultEvent>(), hasLength(1));
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, 0);

      // The session was answered, so the next turn is not rejected.
      final toolMsg = session.messages.lastWhere(
        (m) => m.toolCallId == "art-1",
      );
      expect(toolMsg.role, LlmRole.tool);
    });

    test("updates in place when artifact_id is passed", () async {
      final saved = <({String path, String? entryFile, String? artifactId})>[];
      final client = FakeLlmClient([
        [artifactCall("report/index.html", artifactId: "existing-id")],
        [finish],
      ]);
      await agentOver(
        client,
        saveArtifact: saveAndRecord(saved),
      ).run(userMessage("update it")).toList();

      expect(saved.first.artifactId, "existing-id");
      expect(saved.first.entryFile, "index.html");
    });

    test("rejects a call with no path argument", () async {
      final saved = <({String path, String? entryFile, String? artifactId})>[];
      final client = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "bad",
                  name: artifactToolName,
                  argumentsJson: "{}",
                ),
              ],
            ),
          ),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        saveArtifact: saveAndRecord(saved),
      ).run(userMessage("show me")).toList();

      expect(saved, isEmpty);
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, -1);
      expect(events.whereType<ArtifactEvent>(), isEmpty);
    });
  });

  group("file tools", () {
    group("attachments", () {
      const resource = "0b6f2e0a-1c4d-4f6e-9a1b-2c3d4e5f6a7b-spec.txt";

      BuiltinAgent over(
        List<List<LlmChunk>> turns, {
        List<ApprovalResponse> approvals = const [],
      }) {
        final agent = agentOver(
          FakeLlmClient(turns),
          attachments: true,
          approvals: approvals,
        );
        File(
          p.join(agent.attachmentsDir!, resource),
        ).writeAsStringSync("the spec");
        return agent;
      }

      String attached(BuiltinAgent agent) =>
          p.join(agent.attachmentsDir!, resource);

      test("are read without asking, though outside the workspaces", () async {
        late BuiltinAgent agent;
        agent = over(
          [
            [readCall("PLACEHOLDER")],
            [finish],
          ],
          approvals: [ApprovalResponse.deny],
        );
        (agent.client as FakeLlmClient).turns[0] = [readCall(attached(agent))];
        final events = await agent.run(userMessage("read it")).toList();
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, 0);
        expect(result.output, contains("the spec"));
      });

      test(
        "are refused to write and edit, pointing at attachment_save",
        () async {
          final agent = over([
            [writeCall("PLACEHOLDER", "x")],
            [editCall("PLACEHOLDER", "the", "a")],
            [finish],
          ]);
          final client = agent.client as FakeLlmClient;
          client.turns[0] = [writeCall(attached(agent), "x")];
          client.turns[1] = [editCall(attached(agent), "the", "a")];
          final events = await agent.run(userMessage("change it")).toList();
          for (final result in events.whereType<ToolResultEvent>()) {
            expect(
              result.result.exceptionInfo,
              contains(attachmentSaveToolName),
            );
          }
          expect(File(attached(agent)).readAsStringSync(), "the spec");
        },
      );

      test(
        "are copied by attachment_save into the chat workspace, writable",
        () async {
          final agent = over([
            [
              fileCall(attachmentSaveToolName, {"path": "PLACEHOLDER"}),
            ],
            [finish],
          ]);
          (agent.client as FakeLlmClient).turns[0] = [
            fileCall(attachmentSaveToolName, {"path": attached(agent)}),
          ];
          final events = await agent.run(userMessage("copy it")).toList();

          final copy = File(p.join(agent.workspace, "attachments", "spec.txt"));
          expect(
            events.whereType<ToolResultEvent>().single.result.returnCode,
            0,
          );
          expect(copy.readAsStringSync(), "the spec");
          copy.writeAsStringSync("changed");
          expect(copy.readAsStringSync(), "changed");
        },
      );

      test("attachment_save copies nothing that is not one", () async {
        final agent = over([
          [
            fileCall(attachmentSaveToolName, {"path": "notes.txt"}),
          ],
          [finish],
        ]);
        File(p.join(agent.workspace, "notes.txt")).writeAsStringSync("x");
        final events = await agent.run(userMessage("copy it")).toList();
        expect(
          events.whereType<ToolResultEvent>().single.result.exceptionInfo,
          contains("not an attachment"),
        );
      });

      test("a command is told not to write them", () async {
        final agent = over([
          [bashCall("ls")],
          [finish],
        ]);
        await agent.run(userMessage("look")).toList();
        expect(shell.readOnlys.single, [agent.attachmentsDir]);
      });

      test(
        "attachment_save is offered only where there are attachments",
        () async {
          final withThem = FakeLlmClient([
            [finish],
          ]);
          await agentOver(
            withThem,
            attachments: true,
          ).run(userMessage("hi")).toList();
          final without = FakeLlmClient([
            [finish],
          ]);
          await agentOver(without).run(userMessage("hi")).toList();
          expect(
            withThem.calls.first.tools.map((t) => t.name),
            contains(attachmentSaveToolName),
          );
          expect(
            without.calls.first.tools.map((t) => t.name),
            isNot(contains(attachmentSaveToolName)),
          );
        },
      );
    });

    group("read of an image or a PDF", () {
      final png = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0,
      ]);
      final pdf = Uint8List.fromList(utf8.encode("%PDF-1.4\n"));

      Future<List<AgentEvent>> read(
        String name,
        Uint8List bytes, {
        bool seesImages = true,
        bool seesPdfs = true,
        bool canSave = true,
      }) {
        final agent = agentOver(
          FakeLlmClient([
            [readCall(name)],
            [finish],
          ]),
          seesImages: seesImages,
          seesPdfs: seesPdfs,
          saveResource: canSave ? (filename, _) async => "res-$filename" : null,
        );
        File(p.join(agent.workspace, name)).writeAsBytesSync(bytes);
        return agent.run(userMessage("look")).toList();
      }

      test("comes back as the file, between the call and its result", () async {
        for (final (name, bytes, type) in [
          ("shot.png", png, "image/png"),
          ("spec.pdf", pdf, "application/pdf"),
        ]) {
          final events = await read(name, bytes);
          final image = events.whereType<ImageEvent>().single;
          expect(image.part.resource, "res-$name");
          expect(image.part.mimeType, type);
          expect(
            events.indexOf(image),
            lessThan(events.indexWhere((e) => e is ToolResultEvent)),
          );
          final result = events.whereType<ToolResultEvent>().single.result;
          expect(result.returnCode, 0);
          expect(result.output, contains("attached"));
        }
      });

      test("is known by its bytes, not its name", () async {
        final events = await read("shot.txt", png);
        expect(
          events.whereType<ImageEvent>().single.part.mimeType,
          "image/png",
        );
        final named = await read(
          "notes.png",
          Uint8List.fromList(utf8.encode("hi")),
        );
        expect(named.whereType<ImageEvent>(), isEmpty);
        expect(
          named.whereType<ToolResultEvent>().single.result.output,
          contains("hi"),
        );
      });

      test("answers with its path where the model cannot take it", () async {
        Future<ToolResult> answered(
          String name,
          Uint8List bytes, {
          bool seesImages = true,
          bool seesPdfs = true,
          bool canSave = true,
        }) async {
          final events = await read(
            name,
            bytes,
            seesImages: seesImages,
            seesPdfs: seesPdfs,
            canSave: canSave,
          );
          expect(events.whereType<ImageEvent>(), isEmpty);
          return events.whereType<ToolResultEvent>().single.result;
        }

        final pdfAnswer = await answered("spec.pdf", pdf, seesPdfs: false);
        expect(pdfAnswer.returnCode, 0);
        expect(
          pdfAnswer.output,
          allOf(contains("spec.pdf"), contains("command at that path")),
        );
        expect(
          (await answered("shot.png", png, seesImages: false)).output,
          contains("cannot view"),
        );
        expect(
          (await answered("shot.png", png, canSave: false)).output,
          contains("cannot view"),
        );
        final huge = Uint8List(4000000)..setAll(0, png);
        expect(
          (await answered("huge.png", huge)).exceptionInfo,
          contains("Downscale"),
        );
      });
    });

    test(
      "a read pulls in the subdirectory's AGENTS.md where the gate is on",
      () async {
        final client = FakeLlmClient([
          [readCall("sub/notes.txt")],
          [finish],
        ]);
        final agent = agentOver(
          client,
          memory: const MemorySettings(nested: true),
        );
        Directory(p.join(agent.workspace, "sub")).createSync(recursive: true);
        File(
          p.join(agent.workspace, "sub", "notes.txt"),
        ).writeAsStringSync("hi");
        File(
          p.join(agent.workspace, "sub", "AGENTS.md"),
        ).writeAsStringSync("sub rules");

        final events = await agent.run(userMessage("read it")).toList();

        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.output, contains("hi"));
        expect(result.output, contains("sub rules"));
        expect(result.output, contains("instructions for this directory"));

        final gated = FakeLlmClient([
          [readCall("sub/notes.txt")],
          [finish],
        ]);
        final agentOff = agentOver(
          gated,
          memory: const MemorySettings(nested: false),
        );
        Directory(
          p.join(agentOff.workspace, "sub"),
        ).createSync(recursive: true);
        File(
          p.join(agentOff.workspace, "sub", "notes.txt"),
        ).writeAsStringSync("hi");
        File(
          p.join(agentOff.workspace, "sub", "AGENTS.md"),
        ).writeAsStringSync("sub rules");

        final offEvents = await agentOff.run(userMessage("read it")).toList();

        final offResult = offEvents.whereType<ToolResultEvent>().single.result;
        expect(offResult.output, contains("hi"));
        expect(offResult.output, isNot(contains("sub rules")));
      },
    );

    test(
      "a read outside the workspaces brings the repository's AGENTS.md",
      () async {
        final client = FakeLlmClient([
          [readCall("PLACEHOLDER")],
          [finish],
        ]);
        final agent = agentOver(
          client,
          memory: const MemorySettings(nested: true),
        );
        final repo = p.join(p.dirname(agent.projectWorkspace), "repo");
        Directory(p.join(repo, "src")).createSync(recursive: true);
        File(p.join(repo, "src", "main.c")).writeAsStringSync("int main;");
        File(p.join(repo, "AGENTS.md")).writeAsStringSync("repo rules");
        client.turns[0] = [readCall(p.join(repo, "src", "main.c"))];

        final events = await agent.run(userMessage("read it")).toList();

        expect(
          events.whereType<ToolResultEvent>().single.result.output,
          contains("repo rules"),
        );
        expect(
          events.whereType<InstructionsReadEvent>().single.files.single.path,
          p.join(repo, "AGENTS.md"),
        );
      },
    );

    test("a read in the chat's worktree does not repeat the checkout's "
        "AGENTS.md, already loaded up front", () async {
      final client = FakeLlmClient([
        [readCall("worktree/src/main.c")],
        [finish],
      ]);
      final checkout = p.join(Directory.systemTemp.path, "repo", "AGENTS.md");
      final agent = agentOver(
        client,
        memory: const MemorySettings(nested: true),
        instructions: [
          InstructionFile(
            path: checkout,
            kind: InstructionKind.directory,
            content: "repo rules",
          ),
        ],
      );
      final worktree = p.join(agent.workspace, "worktree");
      Directory(p.join(worktree, "src")).createSync(recursive: true);
      File(p.join(worktree, ".git")).writeAsStringSync("gitdir: elsewhere\n");
      File(p.join(worktree, "AGENTS.md")).writeAsStringSync("repo rules");
      File(p.join(worktree, "src", "main.c")).writeAsStringSync("int main;");

      final events = await agent.run(userMessage("read it")).toList();

      final output = events.whereType<ToolResultEvent>().single.result.output;
      expect(output, contains("int main;"));
      expect(output, isNot(contains("repo rules")));
      expect(events.whereType<InstructionsReadEvent>(), isEmpty);
    });

    test("reading an AGENTS.md does not append it to itself", () async {
      final client = FakeLlmClient([
        [readCall("sub/AGENTS.md")],
        [finish],
      ]);
      final agent = agentOver(
        client,
        memory: const MemorySettings(nested: true),
      );
      Directory(p.join(agent.workspace, "sub")).createSync(recursive: true);
      File(
        p.join(agent.workspace, "sub", "AGENTS.md"),
      ).writeAsStringSync("sub rules");

      final events = await agent.run(userMessage("read it")).toList();

      final output = events.whereType<ToolResultEvent>().single.result.output;
      expect("sub rules".allMatches(output), hasLength(1));
      expect(events.whereType<InstructionsReadEvent>(), isEmpty);
    });

    test("edit and write refuse an existing file that was not read", () async {
      final client = FakeLlmClient([
        [editCall("a.txt", "one", "two")],
        [writeCall("a.txt", "over", id: "write-1")],
        [writeCall("new.txt", "fresh", id: "write-2")],
        [finish],
      ]);
      final agent = agentOver(client);
      File(p.join(agent.workspace, "a.txt")).writeAsStringSync("one");

      final events = await agent.run(userMessage("change it")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      expect(results[0].result.returnCode, isNot(0));
      expect(results[0].result.exceptionInfo, contains("has not been read"));
      expect(results[1].result.exceptionInfo, contains("has not been read"));
      expect(results[2].result.returnCode, 0);
      expect(File(p.join(agent.workspace, "a.txt")).readAsStringSync(), "one");
    });

    test(
      "an edit after a read lands; one after the file changed is refused",
      () async {
        late String file;
        final client = FakeLlmClient([
          [readCall("a.txt")],
          [editCall("a.txt", "one", "two")],
          [editCall("a.txt", "two", "three", id: "edit-2")],
          [bashCall("change it")],
          [editCall("a.txt", "two", "four", id: "edit-3")],
          [finish],
        ]);
        final agent = agentOver(
          client,
          respond: (_) {
            File(file).writeAsStringSync("someone else's text");
            return ok("");
          },
        );
        file = p.join(agent.workspace, "a.txt");
        File(file).writeAsStringSync("one");

        final events = await agent.run(userMessage("change it")).toList();

        final results = events.whereType<ToolResultEvent>().toList();
        expect(results[1].result.returnCode, 0);
        // Its own edit counts as seen: the second needs no read between.
        expect(results[2].result.returnCode, 0);
        expect(results[4].result.exceptionInfo, contains("has changed"));
        expect(File(file).readAsStringSync(), "someone else's text");
      },
    );

    test("the edit tool replaces once, across all, or refuses", () async {
      final client = FakeLlmClient([
        [writeCall("test.txt", "foo bar baz")],
        [editCall("test.txt", "bar", "qux")],
        [readCall("test.txt")],
        [finish],
      ]);
      final events = await agentOver(
        client,
      ).run(userMessage("write, edit, read")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      expect(results[1].result.returnCode, 0);
      expect(results[1].result.output, contains("replaced 1"));
      expect(results[2].result.output, contains("foo qux baz"));

      // Not unique: refused rather than applied at a guess.
      final ambiguous = FakeLlmClient([
        [writeCall("test.txt", "a a a")],
        [editCall("test.txt", "a", "b")],
        [finish],
      ]);
      final refused = await agentOver(
        ambiguous,
      ).run(userMessage("write and edit")).toList();

      final refusedResults = refused.whereType<ToolResultEvent>().toList();
      expect(refusedResults[1].result.returnCode, -1);
      expect(refusedResults[1].result.exceptionInfo, contains("3 times"));

      final all = FakeLlmClient([
        [writeCall("test.txt", "a a a")],
        [editCall("test.txt", "a", "b", replaceAll: true)],
        [readCall("test.txt")],
        [finish],
      ]);
      final replaced = await agentOver(
        all,
      ).run(userMessage("write, edit, read")).toList();

      final replacedResults = replaced.whereType<ToolResultEvent>().toList();
      expect(replacedResults[1].result.returnCode, 0);
      expect(replacedResults[1].result.output, contains("replaced 3"));
      expect(replacedResults[2].result.output, contains("b b b"));
    });

    test("read with offset and limit reads a slice", () async {
      final client = FakeLlmClient([
        [writeCall("lines.txt", "line1\nline2\nline3\nline4\nline5")],
        [readCall("lines.txt", offset: 2, limit: 2)],
        [finish],
      ]);
      final events = await agentOver(
        client,
      ).run(userMessage("write and read")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      expect(results[1].result.output, contains("2: line2"));
      expect(results[1].result.output, contains("3: line3"));
      expect(results[1].result.output, isNot(contains("line1")));
      expect(results[1].result.output, isNot(contains("line4")));
    });

    test("project: prefix writes to the project workspace", () async {
      final client = FakeLlmClient([
        [writeCall("project:shared.txt", "from project")],
        [finish],
      ]);
      final agent = agentOver(client);
      await agent.run(userMessage("write to project")).toList();

      expect(
        File(p.join(agent.projectWorkspace, "shared.txt")).readAsStringSync(),
        "from project",
      );
      expect(File(p.join(agent.workspace, "shared.txt")).existsSync(), isFalse);
    });

    // A path copied out of a command still lands where it meant, and the
    // result says which word the file tools use, so the model learns it.
    test(
      "a workspace variable writes where its prefix would, with a note",
      () async {
        final client = FakeLlmClient([
          [writeCall(r"$ENTOLI_PROJECT_WORKSPACE/shared.txt", "from project")],
          [finish],
        ]);
        final agent = agentOver(client);
        final events = await agent
            .run(userMessage("write to project"))
            .toList();

        expect(
          File(p.join(agent.projectWorkspace, "shared.txt")).readAsStringSync(),
          "from project",
        );
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, 0);
        expect(result.notes.single, contains("was read as `project:`"));
      },
    );

    test("a prefixed path carries no note", () async {
      final client = FakeLlmClient([
        [writeCall("project:shared.txt", "from project")],
        [finish],
      ]);
      final events = await agentOver(
        client,
      ).run(userMessage("write to project")).toList();

      expect(events.whereType<ToolResultEvent>().single.result.notes, isEmpty);
    });

    test("read on a missing file returns an error", () async {
      final client = FakeLlmClient([
        [readCall("nope.txt")],
        [finish],
      ]);
      final events = await agentOver(
        client,
      ).run(userMessage("read missing")).toList();

      expect(events.whereType<ToolResultEvent>().single.result.returnCode, -1);
      expect(
        events.whereType<ToolResultEvent>().single.result.exceptionInfo,
        contains("not found"),
      );
    });

    test("a tool that throws is a failed result, not a thrown one", () async {
      final read = FakeLlmClient([
        [readCall("data.bin")],
        [finish],
      ]);
      final reads = agentOver(read);
      File(
        p.join(reads.workspace, "data.bin"),
      ).writeAsBytesSync([0xFF, 0xFE, 0x00, 0x80]);

      final readEvents = await reads.run(userMessage("read it")).toList();

      expect(readEvents.whereType<ErrorEvent>(), isEmpty);
      final readResult = readEvents.whereType<ToolResultEvent>().single.result;
      expect(readResult.returnCode, -1);
      expect(readResult.exceptionInfo, contains("binary"));
      expect(readResult.exceptionInfo, contains("data.bin"));

      final write = FakeLlmClient([
        [writeCall("blocked/hello.txt", "hi")],
        [finish],
      ]);
      final writes = agentOver(write);
      File(p.join(writes.workspace, "blocked")).writeAsStringSync("a file");

      final writeEvents = await writes.run(userMessage("write it")).toList();

      expect(writeEvents.whereType<ErrorEvent>(), isEmpty);
      final writeResult = writeEvents
          .whereType<ToolResultEvent>()
          .single
          .result;
      expect(writeResult.returnCode, -1);
      expect(writeResult.exceptionInfo, isNotEmpty);

      final edit = FakeLlmClient([
        [editCall("image.png", "a", "b")],
        [finish],
      ]);
      final edits = agentOver(edit);
      File(
        p.join(edits.workspace, "image.png"),
      ).writeAsBytesSync([0x00, 0x01, 0x02]);

      final editEvents = await edits.run(userMessage("edit it")).toList();

      expect(editEvents.whereType<ErrorEvent>(), isEmpty);
      final editResult = editEvents.whereType<ToolResultEvent>().single.result;
      expect(editResult.returnCode, -1);
      expect(editResult.exceptionInfo, isNotEmpty);
    });

    test("an absolute path into the workspace runs without asking", () async {
      final turns = <List<LlmChunk>>[];
      final agent = agentOver(
        FakeLlmClient(turns),
        approveMode: ApproveMode.ask,
      );
      final inside = p.join(agent.workspace, "inside.txt");
      turns
        ..add([writeCall(inside, "in")])
        ..add([finish]);
      final events = await agent.run(userMessage("write inside")).toList();

      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      expect(File(inside).readAsStringSync(), "in");
    });
  });

  group("a path past the workspaces", () {
    /// The file tools reach the machine itself, so in ask mode they are
    /// offered to the user before they run.
    (BuiltinAgent, String) scriptWritingOutside(
      FakeLlmClient client, {
      List<ApprovalResponse> approvals = const [],
    }) {
      final agent = agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: approvals,
      );
      final outside = p.join(p.dirname(agent.projectWorkspace), "outside.txt");
      client.turns
        ..add([writeCall(outside, "there")])
        ..add([finish]);
      return (agent, outside);
    }

    test(
      "is offered to the user before it runs, and the answer rules",
      () async {
        final (agent, outside) = scriptWritingOutside(
          FakeLlmClient([]),
          approvals: [ApprovalResponse.allow],
        );
        final events = await agent.run(userMessage("write outside")).toList();

        expect(
          events
              .whereType<ApprovalRequestEvent>()
              .single
              .approval
              .argumentsText,
          outside,
        );
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, 0);
        expect(result.output, contains("Wrote"));

        final (denied, deniedPath) = scriptWritingOutside(
          FakeLlmClient([]),
          approvals: [ApprovalResponse.deny],
        );
        final refusal = await denied.run(userMessage("write outside")).toList();

        expect(
          refusal
              .whereType<ApprovalRequestEvent>()
              .single
              .approval
              .argumentsText,
          deniedPath,
        );
        final refused = refusal.whereType<ToolResultEvent>().single.result;
        expect(refused.returnCode, -1);
        expect(refused.exceptionInfo, contains("denied"));
        expect(File(deniedPath).existsSync(), isFalse);
      },
    );
  });

  group("the shell a command runs in", () {
    test("the directory a command leaves the shell in is on the result, not "
        "in its output", () async {
      final moved = "/tmp/somewhere/else";
      final client = FakeLlmClient([
        [bashCall("cd somewhere/else")],
        [bashCall("pwd")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        respond: (c) => ok(c.contains("cd") ? "moved" : "here", cwd: moved),
      ).run(userMessage("move and stay")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      // The move is a fact the projection words, so the output stays what the
      // command printed.
      expect(results[0].result.cwd, moved);
      expect(results[1].result.cwd, moved);
      expect(results[0].result.output, "moved");
      expect(results[1].result.output, "here");
    });

    test("and the fact carries into the results of the turn after", () async {
      final moved = "/tmp/somewhere/else";
      final client = FakeLlmClient([
        [bashCall("cd somewhere/else")],
        [bashCall("ls")],
        [finish],
      ]);
      await agentOver(
        client,
        respond: (c) => ok("", cwd: moved),
      ).run(userMessage("move")).toList();

      final again = FakeLlmClient([
        [bashCall("pwd")],
        [finish],
      ]);
      final events = await agentOver(
        again,
        respond: (c) => ok("", cwd: moved),
      ).run(userMessage("stay")).toList();

      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.cwd, moved);
      expect(result.output, "");
    });

    test(
      "the model's timeout reaches the shell, capped by the chat's most, and "
      "a call naming none gets the chat's default",
      () async {
        final client = FakeLlmClient([
          [
            bashCall("a build", extra: {"timeout": 5000}),
          ],
          [
            bashCall("again", extra: {"timeout": 999999999, "restart": true}),
          ],
          [bashCall("unbounded")],
          [finish],
        ]);
        await agentOver(
          client,
          options: const BuiltinOptions(
            commandTimeout: Duration(seconds: 60),
            maxCommandTimeout: Duration(seconds: 90),
          ),
        ).run(userMessage("build")).toList();

        expect(shell.timeouts, [
          const Duration(seconds: 5),
          const Duration(seconds: 90),
          const Duration(seconds: 60),
        ]);
        expect(shell.restarts, [false, true, false]);
        expect(shell.oneShots, [false, false, false]);
      },
    );
  });

  group("memory tools", () {
    late Directory tmp;
    late MemoryStore store;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync("agent_memory_test_");
      store = MemoryStore(const LocalFileSystem(), p.join(tmp.path, "memory"));
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    test("the tools are offered only where there is a store", () async {
      final without = FakeLlmClient([
        [finish],
      ]);
      await agentOver(without).run(userMessage("hi")).toList();
      final withoutTools = without.calls.first.tools.map((t) => t.name).toSet();
      expect(withoutTools, isNot(contains(memorySaveToolName)));
      expect(withoutTools, isNot(contains(memorySearchToolName)));

      final with_ = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        with_,
        memoryStore: store,
      ).run(userMessage("hi")).toList();
      final withTools = with_.calls.first.tools.map((t) => t.name).toSet();
      expect(
        withTools,
        containsAll([
          memorySaveToolName,
          memorySearchToolName,
          memoryUpdateToolName,
          memoryDeleteToolName,
        ]),
      );
    });

    test("memory_save appends to the store, stamped with the chat", () async {
      final client = FakeLlmClient([
        [
          fileCall(memorySaveToolName, {"text": "the user prefers tabs"}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        memoryStore: store,
        memoryChat: "chat-1",
      ).run(userMessage("remember this")).toList();

      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.returnCode, 0);
      final entries = await store.entries();
      expect(entries, hasLength(1));
      expect(entries.single.text, "the user prefers tabs");
      expect(entries.single.chat, "chat-1");
    });

    test("what memory_search puts in the result", () async {
      await store.add("the user prefers tabs over spaces");
      await store.add("notes about the weather");

      // What it is about; not what it is not.
      final client = FakeLlmClient([
        [
          fileCall(memorySearchToolName, {
            "query": "how does the user like code",
          }),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        memoryStore: store,
      ).run(userMessage("look it up")).toList();

      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.returnCode, 0);
      expect(result.output, contains("the user prefers tabs over spaces"));
      expect(result.output, isNot(contains("notes about the weather")));

      // The ids the correction tools take, beside what was found.
      final tabs = (await store.entries()).firstWhere(
        (e) => e.text.contains("prefers tabs"),
      );
      final ids = FakeLlmClient([
        [
          fileCall(memorySearchToolName, {
            "query": "how does the user like code",
          }),
        ],
        [finish],
      ]);
      final idEvents = await agentOver(
        ids,
        memoryStore: store,
      ).run(userMessage("look it up")).toList();

      expect(
        idEvents.whereType<ToolResultEvent>().first.result.output,
        contains("[${tabs.id}]"),
      );

      final empty = FakeLlmClient([
        [
          fileCall(memorySearchToolName, {
            "query": "completely unrelated words",
          }),
        ],
        [finish],
      ]);
      final emptyEvents = await agentOver(
        empty,
        memoryStore: store,
      ).run(userMessage("look it up")).toList();

      expect(
        emptyEvents.whereType<ToolResultEvent>().first.result.returnCode,
        0,
      );
      expect(
        emptyEvents.whereType<ToolResultEvent>().first.result.output,
        contains("No memories match"),
      );
    });

    test(
      "memory_update replaces the fact in place, stamped with the chat",
      () async {
        final entry = await store.add("the user prefers tabs");

        final client = FakeLlmClient([
          [
            fileCall(memoryUpdateToolName, {
              "id": entry.id,
              "text": "the user prefers spaces",
            }),
          ],
          [finish],
        ]);
        final events = await agentOver(
          client,
          memoryStore: store,
          memoryChat: "chat-2",
        ).run(userMessage("correct the note")).toList();

        final result = events.whereType<ToolResultEvent>().first.result;
        expect(result.returnCode, 0);
        final entries = await store.entries();
        expect(entries, hasLength(1));
        expect(entries.single.id, entry.id);
        expect(entries.single.text, "the user prefers spaces");
        expect(entries.single.chat, "chat-2");
      },
    );

    test("memory_update on a deleted id fails and writes nothing", () async {
      final entry = await store.add("a fact that is wrong");
      await store.delete(entry.id);

      final client = FakeLlmClient([
        [
          fileCall(memoryUpdateToolName, {"id": entry.id, "text": "revived"}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        memoryStore: store,
      ).run(userMessage("update")).toList();

      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.returnCode, isNot(0));
      expect(result.exceptionInfo, contains("no memory with id ${entry.id}"));
      expect(await store.entries(), isEmpty);
    });

    test("memory_delete drops the fact, and a missing id is a no-op", () async {
      final entry = await store.add("a fact that is wrong");
      await store.add("a fact that stands");

      final client = FakeLlmClient([
        [
          fileCall(memoryDeleteToolName, {"id": entry.id}),
        ],
        [
          fileCall(memoryDeleteToolName, {"id": "no-such-id"}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        memoryStore: store,
      ).run(userMessage("clean up")).toList();

      final results = events
          .whereType<ToolResultEvent>()
          .map((e) => e.result)
          .toList();
      expect(results.map((r) => r.returnCode), [0, 0]);
      final entries = await store.entries();
      expect(entries, hasLength(1));
      expect(entries.single.text, "a fact that stands");
    });
  });

  group("the sandbox", () {
    // The fake shell confines nothing: the helpers' own tests answer for what
    // the kernel does.
    final helper = _StubSandboxHelper();

    test("a command reaches the shell sandboxed", () async {
      final client = FakeLlmClient([
        [bashCall("echo hi")],
        [finish],
      ]);
      await agentOver(
        client,
        sandboxHelper: helper,
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["echo hi"]);
      expect(shell.sandboxes.single, isNotNull);
      expect(shell.sandboxes.single!.workspace, isNotEmpty);
    });
  });

  group("what the classifier is told the user asked for", () {
    void planUnderWay(BuiltinAgent agent) => writePlan(
      agent.workspace,
      "# Plan\n- [x] read the code\n- [~] run the tests\n",
    );

    test(
      "the message the turn opened on, the goal and the plan's task",
      () async {
        final classifier = FakeClassifier();
        final agent = agentOver(
          FakeLlmClient([
            [bashCall("npm test")],
            [finish],
          ]),
          approveMode: ApproveMode.auto,
          classifier: classifier,
          goal: FakeGoal(const ChatGoal(objective: "ship the release")).read,
          asked: Asked(said: "run the test suite"),
        );
        planUnderWay(agent);
        await agent.run(userMessage("run the test suite")).toList();
        final request = classifier.requests.single!;
        expect(request.asked.said, "run the test suite");
        expect(request.goal, "ship the release");
        expect(request.task, "run the tests");
      },
    );

    test("a goal that is not active is not part of it", () async {
      final classifier = FakeClassifier();
      await agentOver(
        FakeLlmClient([
          [bashCall("npm test")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: classifier,
        goal: FakeGoal(
          const ChatGoal(objective: "ship", status: GoalStatus.paused),
        ).read,
      ).run(userMessage("go")).toList();
      expect(classifier.requests.single?.goal, isNull);
    });

    test("each call is judged knowing the calls made before it", () async {
      final classifier = FakeClassifier();
      final client = FakeLlmClient([
        [bashCall("npm install", id: "c1")],
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "c2",
                  name: "bash",
                  argumentsJson: jsonEncode({"command": "npm run build"}),
                ),
                LlmToolCall(
                  id: "c3",
                  name: "bash",
                  argumentsJson: jsonEncode({"command": "npm test"}),
                ),
              ],
            ),
          ),
        ],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("build and test it")).toList();
      List<String> commandsBefore(int i) => [
        for (final call in classifier.requests[i]?.calls ?? const [])
          jsonDecode(call.argumentsJson)["command"] as String,
      ];
      expect(classifier.requests, hasLength(3));
      expect(commandsBefore(0), isEmpty);
      expect(commandsBefore(1), ["npm install"]);
      expect(
        commandsBefore(2),
        ["npm install", "npm run build"],
        reason: "a call earlier in the same step counts, a later one does not",
      );
    });

    test("a call the user allowed is known to the next one", () async {
      final classifier = FakeClassifier(decision: ClassifierVerdict.ask);
      await agentOver(
        FakeLlmClient([
          [bashCall("git push", id: "c1")],
          [bashCall("git push origin", id: "c2")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("go")).toList();
      List<String> answeredBefore(int i) => [
        for (final answer in classifier.requests[i]?.asked.answered ?? const [])
          jsonDecode(answer.argumentsJson)["command"] as String,
      ];
      expect(answeredBefore(0), isEmpty);
      expect(answeredBefore(1), ["git push"]);
    });

    test("a sub-agent's is its task, not the chat's plan", () async {
      // A sub-agent is a one-shot agent over the chat's own workspace, run
      // on its task; the plan beside it is the parent's.
      final classifier = FakeClassifier();
      final agent = agentOver(
        FakeLlmClient([
          [bashCall("npm test")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: classifier,
        oneShot: true,
        asked: Asked(said: "find why the build fails"),
      );
      planUnderWay(agent);
      final events = await agent
          .run(userMessage("find why the build fails"))
          .toList();
      final request = classifier.requests.single!;
      expect(request.asked.said, "find why the build fails");
      expect(request.task, isNull);
      // It was not handed the plan's tools, so the chat's tasks-left note is
      // not its to receive either.
      expect(events.whereType<SteerEvent>(), isEmpty);
    });
  });

  group("the plan tools", () {
    (BuiltinAgent, String) planAgent(
      FakeLlmClient client, {
      List<String?>? answers,
      GoalReader? goal,
      GoalReviewer? goalReviewer,
      PlanReader? plan,
    }) {
      final agent = agentOver(
        client,
        answers: answers,
        goal: goal,
        goalReviewer: goalReviewer,
        plan: plan,
      );
      return (agent, agent.workspace);
    }

    test("plan_add files the task, under the section it names", () async {
      final client = FakeLlmClient([
        [
          fileCall(planAddToolName, {
            "task": "add parser",
            "details": "Parse the header in `parse.dart`.",
          }),
        ],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client);
      final events = await agent.run(userMessage("plan it")).toList();

      final plan = File(p.join(workspace, "PLAN.md")).readAsStringSync();
      expect(
        plan,
        contains("- [ ] add parser\n  Parse the header in `parse.dart`."),
      );
      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.returnCode, 0);
      expect(result.output, contains("add parser"));
      expect(
        client.sent[1].firstWhere((m) => m.toolCallId == "file-1").text,
        contains("add parser"),
      );

      final sectioned = FakeLlmClient([
        [
          fileCall(planAddToolName, {
            "task": "clone",
            "section": "Setup",
            "details": "Clone it.",
          }),
        ],
        [finish],
      ]);
      final (sectionedAgent, sectionedWorkspace) = planAgent(sectioned);
      await sectionedAgent.run(userMessage("plan it")).toList();

      final setupPlan = File(
        p.join(sectionedWorkspace, "PLAN.md"),
      ).readAsStringSync();
      final setup = setupPlan.indexOf("## Setup");
      expect(setup, greaterThanOrEqualTo(0));
      expect(setupPlan.indexOf("- [ ] clone"), greaterThan(setup));

      final bare = FakeLlmClient([
        [
          fileCall(planAddToolName, {"task": "vague"}),
        ],
        [finish],
      ]);
      final (bareAgent, bareWorkspace) = planAgent(bare);
      final bareEvents = await bareAgent.run(userMessage("plan it")).toList();
      final refused = bareEvents.whereType<ToolResultEvent>().single.result;
      expect(refused.returnCode, -1);
      expect(refused.exceptionInfo, contains("details"));
      expect(File(p.join(bareWorkspace, "PLAN.md")).existsSync(), isFalse);
    });

    test("plan_next takes the first pending task", () async {
      final client = FakeLlmClient([
        [fileCall(planNextToolName, {}, id: "n1")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client);
      writePlan(
        workspace,
        "# Plan\n\n## Tasks\n\n- [ ] one\n  How one is done.\n- [ ] two\n",
      );
      final events = await agent.run(userMessage("go")).toList();

      expect(
        File(p.join(workspace, "PLAN.md")).readAsStringSync(),
        contains("- [~] one"),
      );
      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.output, "Task 1 of 2: one\n\nHow one is done.");

      final exhausted = FakeLlmClient([
        [fileCall(planNextToolName, {}, id: "n2")],
        [finish],
      ]);
      final (done, doneWorkspace) = planAgent(exhausted);
      writePlan(doneWorkspace, "- [x] one\n");
      final doneEvents = await done.run(userMessage("go")).toList();

      expect(
        doneEvents.whereType<ToolResultEvent>().single.result.output,
        "All tasks done.",
      );
    });

    test(
      "plan_done finds the task by number or text, and refuses an ambiguous one",
      () async {
        final client = FakeLlmClient([
          [
            fileCall(planDoneToolName, {"task": "2"}),
          ],
          [finish],
        ]);
        final (agent, workspace) = planAgent(client);
        writePlan(workspace, "- [ ] one\n- [ ] two\n");
        final events = await agent.run(userMessage("go")).toList();

        expect(
          File(p.join(workspace, "PLAN.md")).readAsStringSync(),
          contains("- [x] two"),
        );
        expect(
          events.whereType<ToolResultEvent>().single.result.output,
          contains("1 of 2 tasks done"),
        );

        final byText = FakeLlmClient([
          [
            fileCall(planDoneToolName, {"task": "read"}),
          ],
          [finish],
        ]);
        final (text, textWorkspace) = planAgent(byText);
        writePlan(textWorkspace, "- [ ] read the code\n- [ ] add parser\n");
        await text.run(userMessage("go")).toList();

        expect(
          File(p.join(textWorkspace, "PLAN.md")).readAsStringSync(),
          contains("- [x] read the code"),
        );

        final ambiguous = FakeLlmClient([
          [
            fileCall(planDoneToolName, {"task": "wri"}),
          ],
          [finish],
        ]);
        final (ref, refWorkspace) = planAgent(ambiguous);
        writePlan(refWorkspace, "- [ ] write tests\n- [ ] write docs\n");
        final refEvents = await ref.run(userMessage("go")).toList();

        final result = refEvents.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, -1);
        expect(result.exceptionInfo, contains("more than one task"));
        expect(
          File(p.join(refWorkspace, "PLAN.md")).readAsStringSync(),
          isNot(contains("[x]")),
        );
      },
    );

    test("plan tools without a plan say so and point at plan_add", () async {
      final client = FakeLlmClient([
        [fileCall(planNextToolName, {}, id: "n3")],
        [
          fileCall(planDoneToolName, {"task": "1"}),
        ],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client);
      final events = await agent.run(userMessage("go")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      expect(results[0].result.output, contains(planAddToolName));
      expect(results[1].result.returnCode, -1);
      expect(File(p.join(workspace, "PLAN.md")).existsSync(), isFalse);
    });

    test("present_plan publishes nothing and asks", () async {
      final client = FakeLlmClient([
        [
          fileCall(presentPlanToolName, {"title": "The work"}, id: "pp-1"),
        ],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client, answers: ["go"]);
      writePlan(workspace, "- [ ] one\n- [ ] two\n");
      final events = await agent.run(userMessage("present it")).toList();

      expect(events.whereType<ArtifactEvent>(), isEmpty);

      // The call carries the plan as it was shown: before Go took task one.
      final call = events.whereType<ToolCallEvent>().single.call;
      final card = PlanCard.from(call.card!);
      expect(card?.title, "The work");
      expect(card?.plan, "- [ ] one\n- [ ] two\n");

      final request = events.whereType<QuestionRequestEvent>().single.request;
      expect(request.questions.single.question, contains("The work"));
      expect(request.questions.single.options.map((o) => o.answer), ["go"]);

      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.returnCode, 0);
      expect(result.output, contains("Approved"));
      // The verdict is what the session hands back, so a reload words it
      // the same way.
      expect(
        client.sent[1].firstWhere((m) => m.toolCallId == "pp-1").text,
        contains("Approved"),
      );
    });

    test("Go activates the plan, and the last task done ends it", () async {
      final client = FakeLlmClient([
        [
          fileCall(presentPlanToolName, {"title": "Ship it"}, id: "pp-2"),
        ],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client, answers: ["go"]);
      writePlan(workspace, "- [ ] one\n");
      final events = await agent.run(userMessage("present it")).toList();

      final activated = events.whereType<PlanEvent>().single;
      expect(activated.change, PlanChange.activated);
      expect(activated.title, "Ship it");

      final finishing = FakeLlmClient([
        [
          fileCall(planDoneToolName, {"task": "1"}, id: "d1"),
        ],
        [finish],
      ]);
      final (done, doneWorkspace) = planAgent(finishing);
      writePlan(doneWorkspace, "- [~] one\n");
      final doneEvents = await done.run(userMessage("done")).toList();

      final ended = doneEvents.whereType<PlanEvent>().single;
      expect(ended.change, PlanChange.done);
    });

    test(
      "a request for changes tells the model to revise, not to start",
      () async {
        final client = FakeLlmClient([
          [fileCall(presentPlanToolName, {}, id: "pp-3")],
          [finish],
        ]);
        final (agent, workspace) = planAgent(
          client,
          answers: ["merge tasks 1 and 2"],
        );
        writePlan(workspace, "- [ ] one\n");
        final events = await agent.run(userMessage("present it")).toList();

        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.output, contains("Do not start executing"));
        expect(result.output, contains("present it again"));

        final unanswered = FakeLlmClient([
          [fileCall(presentPlanToolName, {}, id: "pp-4")],
          [finish],
        ]);
        final (held, heldWorkspace) = planAgent(unanswered);
        writePlan(heldWorkspace, "- [ ] one\n");
        final heldEvents = await held.run(userMessage("present it")).toList();

        expect(
          heldEvents.whereType<ToolResultEvent>().single.result.output,
          contains("End the turn"),
        );
      },
    );

    test("Go takes the first task, and plan_done the next", () async {
      final client = FakeLlmClient([
        [fileCall(presentPlanToolName, {}, id: "pp")],
        [
          fileCall(planDoneToolName, {"task": "1"}, id: "d1"),
        ],
        [
          fileCall(planDoneToolName, {"task": "2"}, id: "d2"),
        ],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client, answers: ["go"]);
      final plan = File(p.join(workspace, "PLAN.md"))
        ..writeAsStringSync("- [ ] one\n  Do one.\n- [ ] two\n  Do two.\n");

      final events = await agent.run(userMessage("go on")).toList();

      final results = events.whereType<ToolResultEvent>().toList();
      expect(results[0].result.output, contains("Task 1 of 2: one"));
      expect(results[0].result.output, contains("Do one."));
      expect(results[1].result.output, contains("Task 2 of 2: two"));
      expect(results[1].result.output, contains("Do two."));
      expect(results[2].result.output, contains("All tasks done."));
      expect(
        plan.readAsStringSync(),
        "- [x] one\n  Do one.\n- [x] two\n  Do two.\n",
      );
    });

    test("a reply that stops with tasks left is told what remains, "
        "a bounded number of times", () async {
      final client = FakeLlmClient([
        [saidOnly("Task 1 is done; next I'll do two.")],
        [saidOnly("Still on it.")],
        [saidOnly("Stopping here.")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client);
      writePlan(workspace, "- [x] one\n- [~] two\n- [ ] three\n");

      final events = await agent.run(userMessage("carry on")).toList();

      final nudges = events.whereType<SteerEvent>().toList();
      expect(nudges, hasLength(BuiltinAgent.maxStopNudges));
      final said = nudges.first.message.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("2. two"));
      expect(said, contains("3. three"));
      expect(said, isNot(contains("1. one")));
      expect(
        client.sent,
        hasLength(BuiltinAgent.maxStopNudges + 1),
        reason: "the third stop ends the turn",
      );
    });

    test("a paused, done or cleared plan is not carried on", () async {
      for (final status in [
        PlanStatus.paused,
        PlanStatus.done,
        PlanStatus.cleared,
      ]) {
        final client = FakeLlmClient([
          [saidOnly("Stopping here.")],
          [finish],
        ]);
        final (agent, workspace) = planAgent(
          client,
          plan: () => PlanState(title: "Ship it", status: status),
        );
        writePlan(workspace, "- [~] one\n- [ ] two\n");

        final events = await agent.run(userMessage("carry on")).toList();

        expect(events.whereType<SteerEvent>(), isEmpty, reason: "$status");
        expect(client.sent, hasLength(1), reason: "$status");
      }
    });

    test("an active plan is carried on while any task is open", () async {
      final client = FakeLlmClient([
        [saidOnly("Stopping here.")],
        [saidOnly("Still on it.")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(
        client,
        plan: () => const PlanState(title: "Ship it"),
      );
      writePlan(workspace, "- [ ] one\n");

      final events = await agent.run(userMessage("carry on")).toList();

      final nudges = events.whereType<SteerEvent>().toList();
      expect(nudges, isNotEmpty);
      expect(nudges.first.message.plainText, contains("1. one"));
    });

    test("a pause that lands mid-turn stops the next nudge", () async {
      var state = const PlanState(title: "Ship it");
      final client = FakeLlmClient([
        [saidOnly("Stopping here.")],
        [bashCall("echo pausing")],
        [saidOnly("Paused.")],
      ]);
      final agent = agentOver(
        client,
        plan: () => state,
        respond: (_) {
          state = const PlanState(title: "Ship it", status: PlanStatus.paused);
          return ok("");
        },
      );
      writePlan(agent.workspace, "- [ ] one\n");

      final events = await agent.run(userMessage("carry on")).toList();

      expect(events.whereType<SteerEvent>(), hasLength(1));
      expect(client.sent, hasLength(3));
    });

    test("a plan alone never calls the goal reviewer", () async {
      final reviewer = FakeGoalReviewer([
        const GoalVerdict(GoalVerdictKind.met, "It shipped."),
      ]);
      final client = FakeLlmClient([
        [saidOnly("Stopping here.")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(
        client,
        goalReviewer: reviewer,
        plan: () => const PlanState(title: "Ship it"),
      );
      writePlan(workspace, "- [x] one\n");

      await agent.run(userMessage("carry on")).toList();

      expect(reviewer.read, isEmpty);
    });

    test("a goal that stands takes the stop over from a PLAN.md with no "
        "record", () async {
      final reviewer = FakeGoalReviewer([
        const GoalVerdict(GoalVerdictKind.met, "It shipped."),
      ]);
      final client = FakeLlmClient([
        [saidOnly("Stopping here.")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(
        client,
        goal: FakeGoal(const ChatGoal(objective: "ship")).read,
        goalReviewer: reviewer,
      );
      writePlan(workspace, "- [~] one\n");

      final events = await agent.run(userMessage("carry on")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
      expect(events.whereType<GoalEvent>().single.change, GoalChange.met);
      expect(reviewer.read, hasLength(1));
    });

    test("a reply the provider marks unfinished is told so, "
        "a bounded number of times", () async {
      final client = FakeLlmClient([
        [saidOnly("I'll check the guidance.", stop: LlmStop.unfinished)],
        [saidOnly("I'll look now.", stop: LlmStop.unfinished)],
        [saidOnly("Next I'll read it.", stop: LlmStop.unfinished)],
        [finish],
      ]);
      final (agent, _) = planAgent(client);

      final events = await agent.run(userMessage("any guidance?")).toList();

      final nudges = events.whereType<SteerEvent>().toList();
      expect(nudges, hasLength(BuiltinAgent.maxStopNudges));
      expect(nudges.first.message.plainText, BuiltinAgent.saidButNotDone);
      expect(
        client.sent,
        hasLength(BuiltinAgent.maxStopNudges + 1),
        reason: "the third stop ends the turn",
      );
    });

    test("a reply cut off at the limit runs none of its calls, and ends "
        "failed for Continue", () async {
      final client = FakeLlmClient([
        [
          LlmCompletion(
            message: bashCall("ls", text: "Listing.").message,
            stop: LlmStop.truncated,
          ),
        ],
      ]);
      final agent = agentOver(
        client,
        outputLimit: const LlmOutputLimit(length: 2048, capped: true),
      );

      final events = await agent.run(userMessage("list it")).toList();

      expect(shell.ran, isEmpty);
      expect(events.whereType<ToolResultEvent>(), isEmpty);
      final error = events.whereType<ErrorEvent>().single;
      expect(error.message, contains("maximum response length (2048 tokens)"));
      expect(error.retryable, isFalse);
      expect(client.sent, hasLength(1));
    });

    test("each reply says who wrote it and what it took", () async {
      final client = FakeLlmClient([
        [
          const LlmCompletion(
            message: LlmMessage(role: LlmRole.assistant, text: "hi"),
            usage: LlmUsage(inputTokens: 100, outputTokens: 7),
          ),
        ],
      ]);
      final agent = agentOver(client, provider: "p1");

      final events = await agent.run(userMessage("hello")).toList();

      final said = events.whereType<ContextEvent>().single;
      expect(
        (said.provider, said.model, said.outputTokens),
        ("p1", agent.model, 7),
      );
    });

    test("a refused reply ends failed, saying so", () async {
      final client = FakeLlmClient([
        [saidOnly("", stop: LlmStop.refused)],
      ]);

      final events = await agentOver(client).run(userMessage("hi")).toList();

      expect(
        events.whereType<ErrorEvent>().single.message,
        "The provider refused to answer this request.",
      );
    });

    test("an answer is not a reason to keep going", () async {
      final client = FakeLlmClient([
        [saidOnly("There is none.")],
        [finish],
      ]);
      final (agent, _) = planAgent(client);

      final events = await agent.run(userMessage("any guidance?")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
      expect(client.sent, hasLength(1));
    });

    test("a plan nobody has started is not a reason to keep going", () async {
      final client = FakeLlmClient([
        [saidOnly("Here is the plan.")],
        [finish],
      ]);
      final (agent, workspace) = planAgent(client);
      writePlan(workspace, "- [ ] one\n- [ ] two\n");

      final events = await agent.run(userMessage("plan it")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
      expect(client.sent, hasLength(1));
    });

    test("present_plan with nothing to show is refused", () async {
      final client = FakeLlmClient([
        [fileCall(presentPlanToolName, {}, id: "pp-5")],
        [finish],
      ]);
      final (agent, _) = planAgent(client);
      final events = await agent.run(userMessage("present it")).toList();

      expect(events.whereType<QuestionRequestEvent>(), isEmpty);
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, -1);
      expect(
        events.whereType<ToolResultEvent>().single.result.exceptionInfo,
        contains(planAddToolName),
      );
    });

    test(
      "present_plan rides ask alone, not the artifact's publish path",
      () async {
        // No saveArtifact: the artifact tool goes, present_plan (which
        // publishes nothing) and the plan trio stay, riding the floor like
        // the file tools do.
        final client = FakeLlmClient([
          [saidOnly("nothing to run")],
        ]);
        await agentOver(client).run(userMessage("hi")).toList();
        final tools = client.calls.single.tools.map((t) => t.name).toSet();
        expect(
          tools,
          containsAll([
            planAddToolName,
            planNextToolName,
            planDoneToolName,
            presentPlanToolName,
          ]),
        );
        expect(tools, isNot(contains(artifactToolName)));
      },
    );
  });

  group("the todo tool", () {
    Map<String, Object?> todos(List<(String, String)> items) => {
      "todos": [
        for (final (content, status) in items)
          {"content": content, "status": status},
      ],
    };

    test(
      "a list is read back with what is under way and what is left",
      () async {
        final client = FakeLlmClient([
          [
            fileCall(
              todoToolName,
              todos([
                ("Read the parser", "completed"),
                ("Fix the header", "in_progress"),
                ("Run the tests", "pending"),
              ]),
            ),
          ],
          [saidOnly("done")],
        ]);
        final events = await agentOver(
          client,
        ).run(userMessage("fix it")).toList();

        expect(
          events.whereType<ToolResultEvent>().single.result.output,
          "1 of 3 tasks done.\n"
          "In progress: Fix the header\n"
          "Left:\n"
          "- Run the tests",
        );
      },
    );

    test("two tasks in progress at once are refused", () async {
      final client = FakeLlmClient([
        [
          fileCall(
            todoToolName,
            todos([("one", "in_progress"), ("two", "in_progress")]),
          ),
        ],
        [saidOnly("done")],
      ]);
      final events = await agentOver(client).run(userMessage("go")).toList();

      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.returnCode, isNot(0));
      expect(result.exceptionInfo, contains("Only one task"));
      expect(events.whereType<SteerEvent>(), isEmpty);
    });

    test("a stop with the list unfinished is told once", () async {
      final client = FakeLlmClient([
        [
          fileCall(
            todoToolName,
            todos([("one", "completed"), ("two", "in_progress")]),
          ),
        ],
        [saidOnly("Stopping after one.")],
        [saidOnly("Two is blocked on a decision.")],
        [saidOnly("unreached")],
      ]);
      final events = await agentOver(client).run(userMessage("go")).toList();

      final said = events.whereType<SteerEvent>().single.message.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("- two"));
      expect(said, isNot(contains("- one")));
      expect(client.sent, hasLength(3));
    });

    test("a finished list lets the turn stop", () async {
      final client = FakeLlmClient([
        [
          fileCall(todoToolName, todos([("one", "completed")])),
        ],
        [saidOnly("done")],
      ]);
      final events = await agentOver(client).run(userMessage("go")).toList();

      expect(events.whereType<SteerEvent>(), isEmpty);
    });
  });

  group("a step that would cross the budget", () {
    /// A tool call whose request the provider counted as [tokens], so the step
    /// after it is measured over the threshold.
    LlmCompletion ranWithUsage(int tokens, {String id = "call-1"}) =>
        LlmCompletion(
          message: LlmMessage(
            role: LlmRole.assistant,
            toolCalls: [
              LlmToolCall(
                id: id,
                name: "bash",
                argumentsJson: '{"command": "true"}',
              ),
            ],
          ),
          usage: LlmUsage(inputTokens: tokens, outputTokens: 0),
        );

    const budget = ContextBudget(window: 100000, compactAt: 900);
    const reply = LlmOutputLimit(length: 1000, capped: true);

    Future<SummaryOutcome> answers(
      List<LlmMessage> conversation, {
      required bool folds,
    }) async => const Summarized("The work so far.");

    test(
      "the user's own message is kept word for word above the summary",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(950)],
          [saidOnly("done")],
        ]);
        await agentOver(
          client,
          context: budget,
          outputLimit: reply,
          userTailTokens: 100000,
          summarize: answers,
        ).run(userMessage("run it")).toList();

        final next = client.sent[1];
        expect(next.where((m) => m.role != LlmRole.system).map((m) => m.role), [
          LlmRole.user,
          LlmRole.user,
        ]);
        expect(next[next.length - 2].text, contains("run it"));
        expect(next.last.text, contains("The work so far."));
      },
    );

    test("a second compaction keeps the message once, never the summary "
        "as mail", () async {
      final client = FakeLlmClient([
        [ranWithUsage(950)],
        [ranWithUsage(950, id: "call-2")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        context: budget,
        outputLimit: reply,
        userTailTokens: 100000,
        summarize: answers,
      ).run(userMessage("run it")).toList();

      expect(events.whereType<CompactionEvent>(), hasLength(2));
      final next = client.sent.last;
      final said = next.where((m) => m.role == LlmRole.user).toList();
      expect(said, hasLength(2));
      expect(said.first.text, contains("run it"));
      expect(said.last.text, contains("The work so far."));
    });

    test("the next request is the summary, and the turn goes on", () async {
      final client = FakeLlmClient([
        [ranWithUsage(950)],
        [saidOnly("done")],
      ]);
      final read = <List<LlmMessage>>[];
      final events = await agentOver(
        client,
        context: budget,
        outputLimit: reply,
        summarize: (conversation, {required folds}) {
          read.add(conversation);
          return answers(conversation, folds: folds);
        },
      ).run(userMessage("run it")).toList();

      final marker = events.whereType<CompactionEvent>().single;
      expect(marker.summary, "The work so far.");
      expect(marker.chatTokens, greaterThan(0));
      // What the summarizer read is what the turn had said: the call and its
      // result, the prompt behind them.
      expect(read.single.last.role, LlmRole.tool);
      // The next request is the system prompt and the summary, nothing of the
      // exchange the summary stands in for. The prompt is the one the turn
      // started with, so a rule held there outlives the cut.
      List<String> systemOf(List<LlmMessage> sent) => [
        for (final m in sent.takeWhile((m) => m.role == LlmRole.system)) m.text,
      ];
      expect(systemOf(client.sent[1]), hasLength(2));
      expect(systemOf(client.sent[1]), systemOf(client.sent[0]));
      expect(
        client.sent[1]
            .where((m) => m.role != LlmRole.system)
            .map((m) => m.role),
        [LlmRole.user],
      );
      expect(client.sent[1].last.text, contains("The work so far."));
      // And the turn went on to its answer.
      expect(events.whereType<ErrorEvent>(), isEmpty);
      expect(events.whereType<DoneEvent>(), hasLength(1));
      expect(
        events.whereType<TextDelta>().map((e) => e.text),
        contains("done"),
      );
    });

    test(
      "a summarizer that refuses leaves the conversation as it was",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(950)],
          [saidOnly("done")],
        ]);
        final events = await agentOver(
          client,
          context: budget,
          outputLimit: reply,
          summarize: (conversation, {required folds}) async =>
              const SummaryFailed("no room"),
        ).run(userMessage("run it")).toList();

        // The chat is told why, and no marker is claimed.
        final failed = events.whereType<CompactionEvent>().single;
        expect(failed.summary, isNull);
        expect(failed.reason, "no room");
        // The tool result is still in what the next request sends.
        expect(client.sent[1].any((m) => m.role == LlmRole.tool), isTrue);
        expect(events.whereType<ErrorEvent>(), isEmpty);
      },
    );

    test(
      "a summary that failed is not asked for again at the next step",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(950)],
          [ranWithUsage(950, id: "call-2")],
          [saidOnly("done")],
        ]);
        var asked = 0;
        final events = await agentOver(
          client,
          context: budget,
          outputLimit: reply,
          summarize: (conversation, {required folds}) async {
            asked++;
            return const SummaryFailed("no room");
          },
        ).run(userMessage("run it")).toList();

        expect(asked, 1);
        expect(events.whereType<CompactionEvent>(), hasLength(1));
        expect(events.whereType<ErrorEvent>(), isEmpty);
      },
    );

    test("a resumed turn that compacts does not take its carry-on message back "
        "from the wrong place", () async {
      // A session left on a reply: `resume` wraps its turn in the transient
      // carry-on message, which a compaction replaces along with the rest.
      session.messages.addAll(const [
        LlmMessage(role: LlmRole.user, text: "hello"),
        LlmMessage(role: LlmRole.assistant, text: "working"),
      ]);
      final client = FakeLlmClient([
        [ranWithUsage(950)],
        [saidOnly("done")],
      ]);
      final events = await agentOver(
        client,
        context: budget,
        outputLimit: reply,
        summarize: answers,
      ).resume().toList();

      expect(events.whereType<CompactionEvent>(), hasLength(1));
      expect(events.whereType<ErrorEvent>(), isEmpty);
      expect(events.whereType<DoneEvent>(), hasLength(1));
    });

    test(
      "a provider that reports nothing is not compacted on a guess",
      () async {
        final client = FakeLlmClient([
          [bashCall("true")],
          [saidOnly("done")],
        ]);
        var asked = 0;
        final events = await agentOver(
          client,
          context: const ContextBudget(window: 1000, compactAt: 900),
          outputLimit: const LlmOutputLimit(length: 10, capped: true),
          summarize: (conversation, {required folds}) async {
            asked++;
            return const Summarized("The work so far.");
          },
        ).run(userMessage("run it")).toList();

        expect(asked, 0);
        expect(events.whereType<CompactionEvent>(), isEmpty);
      },
    );

    test(
      "a reply ceiling that would overflow the window compacts below the threshold",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(1000)],
          [saidOnly("done")],
        ]);
        // 1000 of conversation is under the 1900 threshold, but the 1000-token
        // reply ceiling leaves the request no room in a 2000-token window.
        final events = await agentOver(
          client,
          context: const ContextBudget(window: 2000, compactAt: 1900),
          outputLimit: reply,
          summarize: answers,
        ).run(userMessage("run it")).toList();

        expect(events.whereType<CompactionEvent>(), hasLength(1));
      },
    );

    test(
      "a model whose own window is past Total Context compacts at the threshold",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(1000)],
          [saidOnly("done")],
        ]);
        // 1000 of conversation plus the 1000-token reply ceiling would pass
        // Total Context, but the model reads a million: nothing asks for a
        // compaction below the 1900 threshold.
        final events = await agentOver(
          client,
          context: const ContextBudget(
            window: 2000,
            modelWindow: 1000000,
            compactAt: 1900,
          ),
          outputLimit: reply,
          summarize: answers,
        ).run(userMessage("run it")).toList();

        expect(events.whereType<CompactionEvent>(), isEmpty);
        expect(events.whereType<DoneEvent>(), hasLength(1));
      },
    );

    test(
      "a model whose own window is the smaller one compacts before the threshold",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(25000)],
          [saidOnly("done")],
        ]);
        // 25000 is under the 29491 mark, and with the 8192-token default
        // ceiling it leaves a 32k model no room for the reply.
        final events = await agentOver(
          client,
          context: const ContextBudget(
            window: 32768,
            modelWindow: 32768,
            compactAt: 29491,
          ),
          outputLimit: const LlmOutputLimit(),
          summarize: answers,
        ).run(userMessage("run it")).toList();

        expect(events.whereType<CompactionEvent>(), hasLength(1));
      },
    );

    test(
      "a model window smaller than the capped one is no window to measure on",
      () async {
        final client = FakeLlmClient([
          [ranWithUsage(500)],
          [saidOnly("done")],
        ]);
        // A count of zero from the catalog: 500 plus the 1000-token reply
        // ceiling still fits the 2000-token window, so nothing compacts.
        final events = await agentOver(
          client,
          context: const ContextBudget(
            window: 2000,
            modelWindow: 0,
            compactAt: 1900,
          ),
          outputLimit: reply,
          summarize: answers,
        ).run(userMessage("run it")).toList();

        expect(events.whereType<CompactionEvent>(), isEmpty);
        expect(events.whereType<DoneEvent>(), hasLength(1));
      },
    );

    test("an open task list rides the summary, as a reload words it", () async {
      final client = FakeLlmClient([
        [ranWithUsage(950)],
        [saidOnly("done")],
      ]);
      final events = await agentOver(
        client,
        context: budget,
        outputLimit: reply,
        todosBefore: const TodoList([TodoItem("one", TodoStatus.pending)]),
        summarize: answers,
      ).run(userMessage("run it")).toList();

      expect(events.whereType<CompactionEvent>(), hasLength(1));
      expect(client.sent[1].last.text, contains("Your task list"));
      expect(client.sent[1].last.text, contains("one"));
    });
  });

  group("eliding old tool results", () {
    test("the request reads the old result as the note, the session keeping "
        "it whole", () async {
      final client = FakeLlmClient([
        [bashCall("one", id: "c1")],
        [bashCall("two", id: "c2")],
        [finish],
      ]);
      final agent = agentOver(
        client,
        toolResultsKept: 1,
        respond: (command) => ok("ran $command"),
      );

      await agent.run(userMessage("look")).toList();

      // The third request holds both results: the first elided, the second
      // whole.
      final results = client.sent[2]
          .where((m) => m.role == LlmRole.tool)
          .map((m) => m.text)
          .toList();
      expect(results, [ToolResultElision.note, contains("ran two")]);
      // What the turn holds is untouched: a reload words the same, and the
      // next step may elide one result more.
      expect(
        session.conversation
            .where((m) => m.role == LlmRole.tool)
            .map((m) => m.text),
        everyElement(isNot(ToolResultElision.note)),
      );
    });

    test("off, every result reaches the model", () async {
      final client = FakeLlmClient([
        [bashCall("one", id: "c1")],
        [bashCall("two", id: "c2")],
        [finish],
      ]);

      await agentOver(
        client,
        respond: (command) => ok("ran $command"),
      ).run(userMessage("look")).toList();

      expect(
        client.sent[2].where((m) => m.role == LlmRole.tool).map((m) => m.text),
        [contains("ran one"), contains("ran two")],
      );
    });
  });
}

/// A sandbox helper that builds a prefix, so the agent's gate and the shell's
/// sandbox plumbing run without a kernel in the loop; the prefix is the shape
/// the real helper's is.
class _StubSandboxHelper implements SandboxHelper {
  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  }) async => [
    "/bin/entoli-landlock",
    "exec",
    "--workspace",
    sandbox.workspace,
    "--",
  ];
}
