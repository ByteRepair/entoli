import "dart:convert";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/llm/gated_client.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/rate_limit_gate.dart";
import "package:entoli_core/agent/sub_agent.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/agent/builtin_options.dart";

import "../../harness.dart";
import "../../fakes.dart";
import "builtin_fakes.dart";

void main() {
  late BuiltinSession session;
  late FakeShell shell;

  setUp(() => session = BuiltinSession());

  PromptLibrary libraryWithGeneral() => PromptLibrary([
    PromptDocument.parse(
      CompletionKind.agent,
      "general",
      "---\n---\nYou are a general agent.",
    ),
  ]);

  /// The runner under test. [subClient] drives the sub-agent's turns;
  /// [respond] answers its bash commands.
  SubAgentRunner runnerOver(
    FakeLlmClient subClient, {
    ShellResult Function(String)? respond,
  }) {
    shell = FakeShell(respond ?? (_) => ok(""), canRunCommands: true);
    return SubAgentRunner(
      fs: const LocalFileSystem(),
      client: subClient,
      shell: shell,
      workspace: "/tmp/workspace",
      projectWorkspace: "/tmp/project",
      model: "fake-model",
      library: libraryWithGeneral(),
    );
  }

  group("SubAgentRunner", () {
    test("returns the sub-agent's final text", () async {
      final subClient = FakeLlmClient([
        [bashCall("echo hello")],
        [saidOnly("The answer is hello.")],
      ]);
      final runner = runnerOver(subClient);
      final result = await runner.start(
        id: "s1",
        agent: "general",
        prompt: "say hello",
      );

      expect(result.returnCode, 0);
      expect(result.output, contains("The answer is hello."));
      expect(shell.ran, ["echo hello"]);
      // One-shot over the parent's shell: the fan-out's commands get a fresh
      // subshell each, and never the parent's standing one.
      expect(shell.oneShots, [true]);
    });

    test("a missing agent name falls back to general", () async {
      final subClient = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final runner = runnerOver(subClient);
      final result = await runner.start(
        id: "s1",
        agent: "nonexistent",
        prompt: "do something",
      );

      expect(result.returnCode, 0);
      expect(result.output, contains("done"));
    });

    test("an empty result is reported as a failure", () async {
      final subClient = FakeLlmClient([
        [bashCall("true")],
        [saidOnly("")],
      ]);
      final runner = runnerOver(subClient, respond: (c) => ok(""));
      final result = await runner.start(
        id: "s1",
        agent: "general",
        prompt: "do something",
      );

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("no output"));
    });

    test("a sub-agent error is reported, not thrown", () async {
      final subClient = FakeLlmClient([
        [bashCall("echo hi")],
      ])..failures[0] = const LlmException("bad key", statusCode: 401);
      final runner = runnerOver(subClient);
      final result = await runner.start(
        id: "s1",
        agent: "general",
        prompt: "do something",
      );

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("bad key"));
    });

    test("sub-agents are not offered the task or ask_user tools", () async {
      final subClient = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final runner = runnerOver(subClient);
      await runner.start(id: "s1", agent: "general", prompt: "do something");

      final tools = subClient.calls.single.tools.map((t) => t.name).toSet();
      expect(tools, contains("bash"));
      expect(
        tools,
        isNot(anyOf(contains("task"), contains("send_message"))),
        reason: "the work flows down: a sub-agent delegates nothing",
      );
      expect(tools, isNot(contains("start_session")));
      expect(tools, isNot(contains("ask_user")));
    });
  });

  group("BuiltinAgent with task tool", () {
    const done = LlmCompletion(
      message: LlmMessage(role: LlmRole.assistant, text: "done"),
    );

    /// Parent agent with a [SubAgentRunner] backed by [subClient].
    BuiltinAgent agentOver(
      FakeLlmClient parentClient,
      FakeLlmClient subClient, {
      ShellResult Function(String)? respond,
    }) {
      shell = FakeShell(respond ?? (_) => ok(""), canRunCommands: true);
      final runner = SubAgentRunner(
        fs: const LocalFileSystem(),
        client: subClient,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        library: libraryWithGeneral(),
      );
      return BuiltinAgent(
        fs: const LocalFileSystem(),
        session: session,
        client: parentClient,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        options: const BuiltinOptions(),
        approveMode: ApproveMode.never,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        subAgents: runner,
      );
    }

    test("a task call spawns a sub-agent and returns its output", () async {
      final parent = FakeLlmClient([
        [taskCall("general", "say hello", id: "t1")],
        [done],
      ]);
      final sub = FakeLlmClient([
        [saidOnly("hello from the sub-agent")],
      ]);
      final agent = agentOver(parent, sub);
      final events = await agent.run(userMessage("delegate it")).toList();

      // The parent received the sub-agent's text as the tool result.
      final toolResult = events.whereType<ToolResultEvent>().first.result;
      expect(toolResult.callId, "t1");
      expect(toolResult.output, contains("hello from the sub-agent"));
      expect(toolResult.returnCode, 0);
    });

    test("a sub-agent is listed as at work while it runs, and its answer "
        "names its id", () async {
      final parent = FakeLlmClient([
        [taskCall("general", "do it", id: "t1")],
        [done],
      ]);
      final sub = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final agent = agentOver(parent, sub);
      final live = (agent.subAgents! as SubAgentRunner).live;
      final listed = <List<String>>[];
      live.running.addListener(
        () => listed.add([for (final r in live.running.value) r.id]),
      );
      final events = await agent.run(userMessage("delegate")).toList();

      expect(listed, [
        ["t1"],
        <String>[],
      ]);
      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.notes.single, contains("Sub-agent id: t1"));
    });

    test("send_message carries a sub-agent on, its answer the call's "
        "result", () async {
      final parent = FakeLlmClient([
        [taskCall("general", "count files", id: "t1")],
        [
          fileCall(sendMessageToolName, {
            "to": "t1",
            "message": "and directories?",
          }, id: "m1"),
        ],
        [done],
      ]);
      final sub = FakeLlmClient([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      final events = await agentOver(
        parent,
        sub,
      ).run(userMessage("count")).toList();

      final [_, followUp] = events
          .whereType<ToolResultEvent>()
          .map((e) => e.result)
          .toList();
      expect(followUp.callId, "m1");
      expect(followUp.output, contains("two directories"));
    });

    test("send_message to an id no sub-agent has fails, saying so", () async {
      final parent = FakeLlmClient([
        [
          fileCall(sendMessageToolName, {
            "to": "t9",
            "message": "hello?",
          }, id: "m1"),
        ],
        [done],
      ]);
      final sub = FakeLlmClient([]);
      final events = await agentOver(
        parent,
        sub,
      ).run(userMessage("ask")).toList();

      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.exceptionInfo, contains("No sub-agent is called t9"));
      expect(sub.calls, isEmpty);
    });

    test(
      "start_session is offered only where the chat can start one",
      () async {
        final parent = FakeLlmClient([
          [done],
        ]);
        await agentOver(
          parent,
          FakeLlmClient([]),
        ).run(userMessage("hi")).toList();

        final tools = {for (final t in parent.calls.single.tools) t.name};
        expect(tools, containsAll(["task", "send_message"]));
        expect(tools, isNot(contains("start_session")));
      },
    );

    test("a task call with bad arguments is rejected", () async {
      final parent = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "t1",
                  name: "task",
                  argumentsJson: '{"agent": ""}',
                ),
              ],
            ),
          ),
        ],
        [done],
      ]);
      final sub = FakeLlmClient([]);
      final events = await agentOver(
        parent,
        sub,
      ).run(userMessage("delegate")).toList();

      final result = events.whereType<ToolResultEvent>().first.result;
      expect(result.callId, "t1");
      expect(result.exceptionInfo, contains("task"));
      // No sub-agent was started.
      expect(sub.calls, isEmpty);
    });

    // The projection reads a turn's calls back in the order their parts are in,
    // so emitting each as its sub-agent resolved put them into the log — and
    // from there in front of the model — in finishing order, which is not an
    // order the model ever chose.
    test(
      "a fan-out is read back in the order the model asked, not finished",
      () async {
        final parent = FakeLlmClient([
          [
            taskCalls(const [("general", "slow"), ("general", "quick")]),
          ],
          [done],
        ]);
        // The second sub-agent answers in one step and the first in two, so it
        // finishes first.
        final sub = FakeLlmClient([
          [bashCall("sleep")],
          [saidOnly("slow answer")],
          [saidOnly("quick answer")],
        ]);
        final agent = agentOver(parent, sub);
        await agent.run(userMessage("fan out")).toList();

        final asked = parent.sent.last;
        final calls = asked.firstWhere((m) => m.toolCalls.isNotEmpty).toolCalls;
        expect(calls.map((c) => c.id), ["t1", "t2"]);
        expect(
          asked.where((m) => m.role == LlmRole.tool).map((m) => m.toolCallId),
          ["t1", "t2"],
        );
      },
    );

    test("cancel stops running sub-agents", () async {
      final parent = FakeLlmClient([
        [taskCall("general", "long task", id: "t1")],
      ]);
      final sub = FakeLlmClient([
        [bashCall("sleep 10")],
        [saidOnly("done")],
      ]);
      shell = FakeShell(
        (c) => c.startsWith("sleep")
            ? ShellResult(returnCode: 0, output: "")
            : ok(""),
      );
      final runner = SubAgentRunner(
        fs: const LocalFileSystem(),
        client: sub,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        library: libraryWithGeneral(),
      );
      final agent = BuiltinAgent(
        fs: const LocalFileSystem(),
        session: session,
        client: parent,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        approveMode: ApproveMode.never,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        subAgents: runner,
      );

      final events = <AgentEvent>[];
      final doneFuture = agent.run(userMessage("delegate")).forEach(events.add);
      // Let the sub-agent start: the sub-session being asked at all is the
      // published fact the wait reads.
      await waitFor(() => sub.sent.isNotEmpty, what: "the sub-agent to start");
      await agent.cancel();
      await doneFuture;

      // The turn ended without finishing normally.
      expect(events.last, isA<DoneEvent>());
    });
  });

  group("RateLimitGate with sub-agents", () {
    const done = LlmCompletion(
      message: LlmMessage(role: LlmRole.assistant, text: "done"),
    );

    /// A parent + sub-agent pair sharing one gate, both talking through
    /// [ConcurrentFakeLlmClient] so the test can assert the in-flight cap.
    ({
      BuiltinAgent agent,
      ConcurrentFakeLlmClient parentTrack,
      ConcurrentFakeLlmClient subTrack,
      RateLimitGate gate,
    })
    gatedAgent(
      FakeLlmClient parentClient,
      FakeLlmClient subClient, {
      int maxConcurrent = 2,
      Duration initialBackoff = const Duration(seconds: 1),
      Duration maxRetryBudget = const Duration(minutes: 5),
      BuiltinOptions options = const BuiltinOptions(),
      ShellResult Function(String)? respond,
    }) {
      shell = FakeShell(respond ?? (_) => ok(""), canRunCommands: true);
      final gate = RateLimitGate(
        maxConcurrent: maxConcurrent,
        initialBackoff: initialBackoff,
        maxRetryBudget: maxRetryBudget,
      );
      final parentTrack = ConcurrentFakeLlmClient(parentClient);
      final subTrack = ConcurrentFakeLlmClient(subClient);
      final gatedParent = GatedLlmClient(parentTrack, gate);
      final gatedSub = GatedLlmClient(subTrack, gate);
      final runner = SubAgentRunner(
        fs: const LocalFileSystem(),
        client: gatedSub,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        library: libraryWithGeneral(),
        options: options,
        rateLimitGate: gate,
      );
      final agent = BuiltinAgent(
        fs: const LocalFileSystem(),
        session: session,
        client: gatedParent,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        options: options,
        approveMode: ApproveMode.never,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        subAgents: runner,
        rateLimitGate: gate,
      );
      return (
        agent: agent,
        parentTrack: parentTrack,
        subTrack: subTrack,
        gate: gate,
      );
    }

    test(
      "a 5-sub-agent fan-out with maxConcurrent 2 never exceeds 2 in flight",
      () async {
        final parent = FakeLlmClient([
          [
            LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  for (var i = 0; i < 5; i++)
                    LlmToolCall(
                      id: "t$i",
                      name: "task",
                      argumentsJson: jsonEncode({
                        "agent": "general",
                        "prompt": "task $i",
                      }),
                    ),
                ],
              ),
            ),
          ],
          [done],
        ]);
        // Each sub-agent makes one model call then finishes.
        final sub = FakeLlmClient([
          for (var i = 0; i < 5; i++) [saidOnly("result $i")],
        ]);
        final (:agent, :subTrack, :parentTrack, :gate) = gatedAgent(
          parent,
          sub,
          maxConcurrent: 2,
          options: const BuiltinOptions(maxConcurrentSubAgents: 5),
        );

        await agent.run(userMessage("fan out")).toList();

        // The sub-agents' model calls never exceeded 2 in flight.
        expect(subTrack.maxConcurrent, lessThanOrEqualTo(2));
        expect(subTrack.maxConcurrent, greaterThan(0));
      },
    );

    test(
      "429 on a sub-agent pauses all siblings and resumes after the cooldown",
      () async {
        // 3 sub-agents. The first sub-agent call gets a 429, then succeeds on
        // retry; the other two succeed on the first try. With maxConcurrent 1,
        // the 429's cooldown gates the others — they wait, then run.
        final parent = FakeLlmClient([
          [
            LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  for (var i = 0; i < 3; i++)
                    LlmToolCall(
                      id: "t$i",
                      name: "task",
                      argumentsJson: jsonEncode({
                        "agent": "general",
                        "prompt": "task $i",
                      }),
                    ),
                ],
              ),
            ),
          ],
          [done],
        ]);
        // Sub-agent turns: call 0 -> 429 then success; calls 1, 2 -> success.
        // FakeLlmClient uses one entry per call, in order, and _at is global
        // across the three concurrent sub-agents — but with maxConcurrent 1
        // they serialize, so the order is deterministic.
        final sub =
            FakeLlmClient([
                [saidOnly("first")], // at=0: 429
                [saidOnly("first")], // at=1: retry succeeds
                [saidOnly("second")], // at=2: sub-agent 1
                [saidOnly("third")], // at=3: sub-agent 2
              ])
              ..failures[0] = const LlmException(
                "rate limited",
                statusCode: 429,
                retryable: true,
              );
        final (:agent, :subTrack, :parentTrack, :gate) = gatedAgent(
          parent,
          sub,
          maxConcurrent: 1,
          initialBackoff: const Duration(milliseconds: 50),
          options: const BuiltinOptions(maxConcurrentSubAgents: 3),
        );

        final events = await agent.run(userMessage("fan out")).toList();

        // All three sub-agents finished despite the first's 429, the first
        // recovering through the gate.
        final answers = events.whereType<ToolResultEvent>().toList();
        expect(answers, hasLength(3));
        expect(answers.every((e) => e.result.returnCode == 0), isTrue);
      },
    );

    test(
      "429 retry budget exhaustion reports an error instead of looping",
      () async {
        // A sub-agent whose every call 429s. The gate's budget is tiny so the
        // agent gives up quickly.
        final parent = FakeLlmClient([
          [
            LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  LlmToolCall(
                    id: "t0",
                    name: "task",
                    argumentsJson: jsonEncode({
                      "agent": "general",
                      "prompt": "task 0",
                    }),
                  ),
                ],
              ),
            ),
          ],
          [done],
        ]);
        // Every sub-agent call 429s.
        final sub = FakeLlmClient([
          for (var i = 0; i < 20; i++) [saidOnly("never")],
        ]);
        for (var i = 0; i < 20; i++) {
          sub.failures[i] = const LlmException(
            "rate limited",
            statusCode: 429,
            retryable: true,
          );
        }
        final (:agent, :subTrack, :parentTrack, :gate) = gatedAgent(
          parent,
          sub,
          maxConcurrent: 1,
          initialBackoff: const Duration(milliseconds: 10),
          maxRetryBudget: const Duration(milliseconds: 200),
        );

        final events = await agent.run(userMessage("fan out")).toList();

        // The sub-agent failed — its result carries the 429.
        final result = events
            .whereType<ToolResultEvent>()
            .firstWhere((e) => e.result.callId == "t0")
            .result;
        expect(result.returnCode, -1);
        expect(result.exceptionInfo, contains("429"));
      },
    );

    test("429 with no gate falls back to maxAttempts", () async {
      // The original per-agent path: no rateLimitGate, no GatedLlmClient.
      // A sub-agent call 429s 4 times then the agent gives up.
      final parent = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "t0",
                  name: "task",
                  argumentsJson: jsonEncode({
                    "agent": "general",
                    "prompt": "task 0",
                  }),
                ),
              ],
            ),
          ),
        ],
        [done],
      ]);
      final sub = FakeLlmClient([
        for (var i = 0; i < 10; i++) [saidOnly("never")],
      ]);
      for (var i = 0; i < 10; i++) {
        sub.failures[i] = const LlmException(
          "rate limited",
          statusCode: 429,
          retryable: true,
        );
      }
      shell = FakeShell((_) => ok(""), canRunCommands: true);
      // No gate, no GatedLlmClient — raw clients.
      final runner = SubAgentRunner(
        fs: const LocalFileSystem(),
        client: sub,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        library: libraryWithGeneral(),
        // The count of attempts is the subject, not the 1s/2s/4s between.
        options: const BuiltinOptions(retryBackoff: Duration.zero),
      );
      final agent = BuiltinAgent(
        fs: const LocalFileSystem(),
        session: session,
        client: parent,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        approveMode: ApproveMode.never,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        subAgents: runner,
      );

      final events = await agent.run(userMessage("fan out")).toList();

      // The sub-agent gave up after maxAttempts 429s.
      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "t0")
          .result;
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("429"));
      // Only 4 attempts were made (the fake's _at advanced 4 times).
      expect(sub.calls, hasLength(4));
    });
  });

  group("an agent's own tools", () {
    SubAgentRunner runnerFor(FakeLlmClient client) {
      shell = FakeShell((_) => ok("found"), canRunCommands: true);
      return SubAgentRunner(
        fs: const LocalFileSystem(),
        client: client,
        shell: shell,
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        library: PromptLibrary([
          ...libraryWithGeneral().entries(CompletionKind.agent),
          PromptDocument.parse(
            CompletionKind.agent,
            "looker",
            "---\ntools: read, bash(readonly)\n---\nYou look.",
          ),
        ]),
      );
    }

    String systemOf(FakeLlmClient client) => [
      for (final m in client.sent.first)
        if (m.role == LlmRole.system) m.text,
    ].join("\n");

    test(
      "are all a sub-agent is offered, and its prompt is built from them",
      () async {
        final client = FakeLlmClient([
          [saidOnly("done")],
        ]);
        await runnerFor(
          client,
        ).start(id: "s1", agent: "looker", prompt: "look");

        final tools = client.calls.first.tools;
        expect([for (final tool in tools) tool.name], ["read", "bash"]);
        expect(tools.last.description, contains("Read-only"));
        expect(systemOf(client), contains("a command that only reads"));
        expect(systemOf(client), contains("You look."));
      },
    );

    test(
      "a read-only shell runs what only reads and refuses the rest",
      () async {
        final client = FakeLlmClient([
          [bashCall("ls | grep x", id: "c1")],
          [bashCall("rm -rf src", id: "c2")],
          [bashCall("grep x > out.txt", id: "c3")],
          [saidOnly("done")],
        ]);
        await runnerFor(
          client,
        ).start(id: "s1", agent: "looker", prompt: "look");

        expect(shell.ran, ["ls | grep x"]);
        final results = [
          for (final m in client.sent.last)
            if (m.role == LlmRole.tool) m.text,
        ];
        expect(results, hasLength(3));
        expect(results[1], contains("read-only"));
        expect(results[2], contains("read-only"));
      },
    );

    test(
      "an agent with no list keeps the full shell and the file tools",
      () async {
        final client = FakeLlmClient([
          [saidOnly("done")],
        ]);
        await runnerFor(
          client,
        ).start(id: "s1", agent: "general", prompt: "work");

        final names = [for (final tool in client.calls.first.tools) tool.name];
        expect(names, containsAll(["read", "write", "edit", "bash"]));
        expect(systemOf(client), isNot(contains("only reads")));
      },
    );
  });
}
