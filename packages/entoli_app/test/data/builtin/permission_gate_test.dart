import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_shell/sandbox_grants.dart" show systemTemps;
import "package:entoli_core/agent/tools/agent_tool.dart"
    show AgentCapabilities, ToolOffer;
import "package:entoli_core/agent/tools/bash_tool.dart" show BashTool;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/sandbox_exit.dart";
import "package:entoli_core/model/project_folder.dart"
    show ProjectFolder, RepositoryFolder;
import "package:entoli_core/model/sandbox_grant.dart";
import "package:entoli_core/model/shell.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

void main() {
  late BuiltinSession session;
  late FakeShell shell;

  /// Where the chat's own workspace is — set by `agentOver` beside `shell`,
  /// so the tests can lay files beside what the agent operates on.
  late String workspaceDir;

  /// The rules the agent's policy reader answers with, live: a test edits
  /// them mid-turn the way a settings page does.
  late List<PermissionRule> liveRules;

  /// The chat's mode the policy reader answers with, live like the rules.
  var liveMode = ApproveMode.ask;

  /// The classifier model the policy reader names, live like the mode.
  ModelChoice liveClassifier = (providerId: null, modelId: null);

  setUp(() {
    session = BuiltinSession();
    liveClassifier = (providerId: null, modelId: null);
  });

  final finish = saidOnly("done");

  /// A real folder outside the workspaces, gone at the end of the test: a
  /// persisted grant reaches the turn only while it is a folder on disk.
  String folder(String name) {
    final dir = Directory.systemTemp.createTempSync(name);
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return dir.path;
  }

  /// The [which]'th tool result a turn reported, zero-based — the record the
  /// outcome rides on.
  ToolResult results(List<AgentEvent> events, {int which = 0}) =>
      events.whereType<ToolResultEvent>().toList()[which].result;

  /// The agent under test, carrying [rules]; the rest mirrors `agentOver` in
  /// builtin_agent_test.dart.
  BuiltinAgent agentOver(
    FakeLlmClient client, {
    List<PermissionRule> permissions = const [],
    List<String> writableDirs = const [],
    List<ApprovalResponse> approvals = const [],
    ApproveMode? approveMode = ApproveMode.never,
    SandboxHelper? sandboxHelper,
    bool sandboxed = true,
    Set<SandboxGrant> grants = const {...SandboxGrant.values},
    ShellResult Function(String)? respond,
    PermissionClassifier? classifier,
    PermissionClassifier? Function(ModelChoice)? classifierFor,
    void Function()? onBanner,
    FakeWebSearch? webSearch,
    AgentCapabilities caps = AgentCapabilities.full,
    ProjectFolder? projectFolder,
    String? guestRoot,
  }) {
    final tempDir = Directory.systemTemp.createTempSync("agent-gate-test");
    final project = p.join(tempDir.path, "project-ws");
    final chat = p.join(project, "chats", "chat-1");
    Directory(chat).createSync(recursive: true);
    addTearDown(() => tempDir.deleteSync(recursive: true));
    workspaceDir = chat;
    shell = FakeShell(
      respond ?? (_) => ok(""),
      canRunCommands: true,
      home: "/home/u",
      guestRoot: guestRoot,
    );
    final allowed = [...approvals];
    liveRules = [...permissions];
    return BuiltinAgent(
      fs: const LocalFileSystem(),
      session: session,
      client: client,
      shell: shell,
      workspace: chat,
      projectWorkspace: project,
      projectFolder: projectFolder,
      model: "fake-model",
      approveMode: approveMode,
      approve: (approval) async {
        onBanner?.call();
        final answer = allowed.isEmpty
            ? ApprovalResponse.allow
            : allowed.removeAt(0);
        // What the repository does before an "always" answer reaches the
        // turn: the derived rule is written where the next read finds it.
        if (answer == ApprovalResponse.alwaysAllowChat ||
            answer == ApprovalResponse.alwaysAllowProject) {
          final rule = ruleFromApproval(approval);
          if (rule != null) liveRules.add(rule);
        }
        return answer;
      },
      answer: (request) => Future.value(request.unanswered),
      sandboxHelper: _StubHelper(),
      policy: () async => StandingPermissions(
        permissions: liveRules,
        writableDirs: writableDirs,
        sandboxed: sandboxed,
        grants: grants,
        approveMode: liveMode,
        classifier: liveClassifier,
      ),
      classifier: classifier,
      classifierFor: classifierFor,
      webSearch: webSearch,
      caps: caps,
    );
  }

  group("permission rules", () {
    test("a rule-allow runs the command without asking", () async {
      final client = FakeLlmClient([
        [bashCall("git status --short")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git status *",
            decision: PermissionDecision.allow,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["git status --short"]);
    });

    test("a rule-deny refuses without running or asking", () async {
      final client = FakeLlmClient([
        [bashCall("git push")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git push",
            decision: PermissionDecision.deny,
          ),
        ],
      ).run(userMessage("go")).toList();
      final text = events
          .whereType<ToolResultEvent>()
          .map((r) => [r.result.output, r.result.exceptionInfo ?? ""].join(" "))
          .join();
      expect(text, contains("permission rule"));
      expect(shell.ran, isEmpty);
    });

    test("an uncovered command falls through to the mode: ask waits", () async {
      final client = FakeLlmClient([
        [bashCall("curl example.com")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.deny],
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git *",
            decision: PermissionDecision.allow,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.ran, isEmpty);
    });

    test("a compound command needs an allow per segment", () async {
      final client = FakeLlmClient([
        [bashCall("git status && curl example.com")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.deny],
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git status",
            decision: PermissionDecision.allow,
          ),
        ],
      ).run(userMessage("go")).toList();
      // `curl example.com` found no allow, so the banner denied it.
      expect(shell.ran, isEmpty);
    });

    test("a fully-covered compound runs", () async {
      final client = FakeLlmClient([
        [bashCall("git status && git diff --stat")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git *",
            decision: PermissionDecision.allow,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.ran, hasLength(1));
    });

    test(
      "a rule-allow command the parse cannot model is escalated, not run",
      () async {
        final client = FakeLlmClient([
          [bashCall(r'echo "unclosed')],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.ask,
          approvals: [ApprovalResponse.deny],
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "echo *",
              decision: PermissionDecision.allow,
            ),
          ],
        ).run(userMessage("go")).toList();
        // Escalated to the banner, never run silently.
        expect(shell.ran, isEmpty);
        expect(events.whereType<ApprovalRequestEvent>(), isNotEmpty);
      },
    );

    test(
      "a bare command an Always answer covered is not asked again",
      () async {
        // The shape the live run tripped over: Always writes `npm test *`, and
        // the next call is the bare `npm test`, with nothing after the space;
        // `npm test` so the tier does not cover it first.
        final client = FakeLlmClient([
          [bashCall("npm test")],
          [bashCall("npm test")],
          [bashCall("npm test --watch")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.ask,
          approvals: [ApprovalResponse.alwaysAllowChat],
        ).run(userMessage("go")).toList();
        final requests = events.whereType<ApprovalRequestEvent>().toList();
        expect(
          requests,
          hasLength(1),
          reason: "the Always answer covers the bare command and its args",
        );
        expect(shell.ran, ["npm test", "npm test", "npm test --watch"]);
      },
    );

    test("a plain allow is one-shot: the next call asks again", () async {
      final client = FakeLlmClient([
        [bashCall("npm test")],
        [bashCall("npm test")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow, ApprovalResponse.deny],
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["npm test"]);
    });

    test("a deny on any segment of a compound refuses the whole", () async {
      final client = FakeLlmClient([
        [bashCall("git status && rm -rf build")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git status *",
            decision: PermissionDecision.allow,
          ),
          const PermissionRule(
            tool: "bash",
            pattern: "rm *",
            decision: PermissionDecision.deny,
          ),
        ],
      ).run(userMessage("go")).toList();
      final text = events
          .whereType<ToolResultEvent>()
          .map((r) => [r.result.output, r.result.exceptionInfo ?? ""].join(" "))
          .join();
      expect(text, contains("permission rule"));
      expect(shell.ran, isEmpty);
      // No banner: the user's deny is not re-litigated by asking.
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
    });
  });

  group("the recorded outcome", () {
    final allowGit = const PermissionRule(
      tool: "bash",
      pattern: "git status *",
      decision: PermissionDecision.allow,
      origin: PermissionTier.chat,
    );
    final denyRm = const PermissionRule(
      tool: "bash",
      pattern: "rm *",
      decision: PermissionDecision.deny,
      origin: PermissionTier.project,
    );

    test("a rule-allow records the rule and its tier", () async {
      final client = FakeLlmClient([
        [bashCall("git status")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [allowGit],
      ).run(userMessage("go")).toList();
      final result = results(events);
      expect(result.decidedBy, PermissionSource.rule);
      expect(result.decidedTier, [PermissionTier.chat]);
    });

    test("a rule-deny records the refusing tier", () async {
      final client = FakeLlmClient([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.never,
        permissions: [denyRm],
      ).run(userMessage("go")).toList();
      final result = results(events);
      expect(result.decidedBy, PermissionSource.rule);
      expect(result.decidedTier, [PermissionTier.project]);
    });

    test("a compound covered by two tiers records both", () async {
      final client = FakeLlmClient([
        [bashCall("git status && git log --oneline")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.never,
        permissions: [
          allowGit,
          const PermissionRule(
            tool: "bash",
            pattern: "git log *",
            decision: PermissionDecision.allow,
            origin: PermissionTier.project,
          ),
        ],
      ).run(userMessage("go")).toList();
      final result = results(events);
      expect(result.decidedBy, PermissionSource.rule);
      expect(result.decidedTier, [PermissionTier.chat, PermissionTier.project]);
    });

    test("a banner answer records you, once", () async {
      // A command the parse does not cover: the banner is what decided it.
      final client = FakeLlmClient([
        [bashCall("python3 build.py")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
      ).run(userMessage("go")).toList();
      final result = results(events);
      expect(result.decidedBy, PermissionSource.human);
      expect(result.decidedTier, [PermissionTier.once]);
    });

    test("never mode records the mode", () async {
      // A command the parse does not cover: `never` is what decides it.
      final client = FakeLlmClient([
        [bashCall("python3 build.py")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.never,
      ).run(userMessage("go")).toList();
      final result = results(events);
      expect(result.decidedBy, PermissionSource.mode);
      expect(result.decidedTier, isEmpty);
    });

    test(
      "auto mode records the sandbox, or the classifier without one",
      () async {
        for (final (sandboxed, source) in [
          (true, PermissionSource.sandbox),
          (false, PermissionSource.classifier),
        ]) {
          final client = FakeLlmClient([
            [bashCall("python3 build.py")],
            [finish],
          ]);
          final events = await agentOver(
            client,
            approveMode: ApproveMode.auto,
            sandboxed: sandboxed,
            classifier: FakeClassifier(decision: ClassifierVerdict.allow),
          ).run(userMessage("go")).toList();
          expect(results(events).decidedBy, source);
          expect(results(events).decidedTier, isEmpty);
        }
      },
    );
  });

  group("auto mode with no sandbox", () {
    test("a read the parse proves non-modifying runs silently", () async {
      // The live shape this pins: no rules and mode auto, the parse rates
      // `git status` non-modifying, so neither classifier nor banner sees it.
      final client = FakeLlmClient([
        [bashCall("git status")],
        [finish],
      ]);
      final classifier = FakeClassifier()
        ..decide = (_, _) => ClassifierVerdict.allow;
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifier: classifier,
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["git status"]);
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      // The deterministic tier decides before the classifier is paid for.
      expect(classifier.classified, isEmpty);
    });

    // A granted directory is the workspace's own permissions to the sandbox;
    // the classifier, not told, read a write there as one past the workspace
    // and asked.
    test(
      "the classifier is told the project workspace and the grants",
      () async {
        final repo = folder("repo");
        final client = FakeLlmClient([
          [bashCall("make -C $repo")],
          [finish],
        ]);
        final classifier = FakeClassifier();
        await agentOver(
          client,
          approveMode: ApproveMode.auto,
          sandboxed: false,
          classifier: classifier,
          writableDirs: [repo],
        ).run(userMessage("go")).toList();

        expect(classifier.alsoWritable.single, [
          p.dirname(p.dirname(workspaceDir)),
          repo,
        ]);
      },
    );

    test("a denied command is refused, not run", () async {
      final client = FakeLlmClient([
        [bashCall("rm -rf /")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifier: FakeClassifier()..decide = (_, _) => ClassifierVerdict.deny,
      ).run(userMessage("clean")).toList();

      expect(shell.ran, isNot(contains("rm -rf /")));
      expect(results(events).returnCode, -1);
      expect(results(events).exceptionInfo, contains("Denied"));
    });

    test("a write past the workspace the classifier asks escalates", () async {
      final client = FakeLlmClient([
        [bashCall("cp notes.txt /etc/notes-backup")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        approvals: [ApprovalResponse.deny],
        classifier: FakeClassifier(decision: ClassifierVerdict.ask),
      ).run(userMessage("go")).toList();
      expect(shell.ran, isEmpty);

      final allowedClient = FakeLlmClient([
        [bashCall("cp notes.txt /etc/notes-backup")],
        [finish],
      ]);
      final allowedEvents = await agentOver(
        allowedClient,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        approvals: [ApprovalResponse.allow],
        classifier: FakeClassifier(decision: ClassifierVerdict.ask),
      ).run(userMessage("go")).toList();
      expect(allowedEvents.whereType<ApprovalRequestEvent>().length, 1);
      expect(shell.ran.last, contains("cp notes.txt"));
    });

    List<LlmChunk> commands(List<String> names) => [
      LlmCompletion(
        message: LlmMessage(
          role: LlmRole.assistant,
          toolCalls: [
            for (final name in names)
              LlmToolCall(
                id: name,
                name: "bash",
                argumentsJson: '{"command":"$name"}',
              ),
          ],
        ),
      ),
    ];

    test("a classifier model picked mid-turn judges the next call", () async {
      final client = FakeLlmClient([
        commands(["a", "b", "c", "d", "e"]),
        [finish],
      ]);
      var banners = 0;
      final classifier = FakeClassifier();
      await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifierFor: (model) => model.providerId == null ? null : classifier,
        onBanner: () {
          if (++banners == 3) {
            liveClassifier = (providerId: "judge", modelId: null);
          }
        },
      ).run(userMessage("go")).toList();

      expect(banners, 3);
      expect(classifier.classified, hasLength(2));
      expect(shell.ran, hasLength(5));
    });

    test("asks in a row do not make the calls after them ask", () async {
      final client = FakeLlmClient([
        commands(["a", "b", "c", "d", "e"]),
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifier: FakeClassifier()
          ..decide = (_, arguments) => arguments.contains(RegExp('"[abc]"'))
              ? ClassifierVerdict.ask
              : ClassifierVerdict.allow,
      ).run(userMessage("go")).toList();

      expect(events.whereType<ApprovalRequestEvent>(), hasLength(3));
      expect(shell.ran, hasLength(5));
    });

    test("no classifier falls back to asking for every command", () async {
      // A command the parse does not cover: `auto` with no classifier falls
      // back to asking, where a bare `ls` would run from the tier.
      final client = FakeLlmClient([
        [bashCall("touch note.txt")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
      ).run(userMessage("list")).toList();

      // Only the bash command asks — the finish is a text reply.
      expect(events.whereType<ApprovalRequestEvent>().length, 1);
    });

    test("webfetch goes through the classifier in auto mode", () async {
      final client = FakeLlmClient([
        [fetchCall("https://example.com")],
        [finish],
      ]);
      final web = FakeWebSearch(
        fetchResult: (_) => const ShellResult(returnCode: 0, output: "page"),
      );
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifier: FakeClassifier(decision: ClassifierVerdict.deny),
        webSearch: web,
      ).run(userMessage("fetch")).toList();

      expect(web.fetched, isEmpty);
      final result = events.whereType<ToolResultEvent>().first;
      expect(result.result.exceptionInfo, contains("Denied"));
    });

    test("a rule decides ahead of the classifier", () async {
      final client = FakeLlmClient([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.auto,
        sandboxed: false,
        classifier: FakeClassifier(decision: ClassifierVerdict.allow),
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "rm *",
            decision: PermissionDecision.deny,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.ran, isEmpty);
    });
  });

  group("the deterministic tiers", () {
    test("a read-only command runs without a banner in ask mode", () async {
      final client = FakeLlmClient([
        [bashCall("ls -la")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["ls -la"]);
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
    });

    test("an ask rule still shows the read-only command it names", () async {
      final client = FakeLlmClient([
        [bashCall("ls -la")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "ls *",
            decision: PermissionDecision.ask,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(
        events.whereType<ApprovalRequestEvent>(),
        hasLength(1),
        reason: "the user's always-show-me outranks the parse's tier",
      );
    });

    test("a push stays on the banner path", () async {
      final client = FakeLlmClient([
        [bashCall("git push")],
        [finish],
      ]);
      final agent = agentOver(client, approveMode: ApproveMode.ask);
      final events = await agent.run(userMessage("go")).toList();
      expect(events.whereType<ApprovalRequestEvent>(), hasLength(1));
      // The harness's default answers the banner: the test pins that the banner
      // is where the answer came from, not the parse's vouch.
      expect(shell.ran, hasLength(1));
    });

    test("a fetcher command rides the network rules", () async {
      final client = FakeLlmClient([
        [bashCall("curl https://example.com")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [
          const PermissionRule(
            tool: "webfetch",
            pattern: "*",
            decision: PermissionDecision.allow,
          ),
        ],
        webSearch: FakeWebSearch(),
      ).run(userMessage("go")).toList();
      expect(shell.ran, hasLength(1));
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
    });

    test("a fetcher with no standing answer still asks", () async {
      final client = FakeLlmClient([
        [bashCall("curl https://example.com")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
      ).run(userMessage("go")).toList();
      // The banner is where the standing answer comes from; the harness's
      // default allows it.
      expect(events.whereType<ApprovalRequestEvent>(), hasLength(1));
      expect(shell.ran, hasLength(1));
    });

    test("a denied domain refuses the fetcher command outright", () async {
      final client = FakeLlmClient([
        [bashCall("curl https://evil.example/steal")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        permissions: [
          const PermissionRule(
            tool: "webfetch",
            pattern: "evil.example",
            decision: PermissionDecision.deny,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.ran, isEmpty);
      final result = results(events);
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("Denied by a permission rule"));
    });
  });

  test("a turn with Landlock off runs nothing confined", () async {
    final client = FakeLlmClient([
      [bashCall("touch /etc/x")],
      [finish],
    ]);
    await agentOver(client, sandboxed: false).run(userMessage("go")).toList();
    expect(shell.ran, ["touch /etc/x"]);
    expect(shell.sandboxes, [isNull]);
  });

  group("a rule's sandbox", () {
    const unconfinedPodman = PermissionRule(
      tool: "bash",
      pattern: "podman *",
      unconfined: true,
    );

    test("an unconfined rule runs its command outside the sandbox", () async {
      final client = FakeLlmClient([
        [bashCall("podman ps")],
        [finish],
      ]);
      await agentOver(
        client,
        permissions: [unconfinedPodman],
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["podman ps"]);
      expect(shell.sandboxes, [isNull]);
    });

    test("with no decision of its own, the mode still asks", () async {
      final client = FakeLlmClient([
        [bashCall("podman ps")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
        permissions: [unconfinedPodman],
      ).run(userMessage("go")).toList();
      expect(events.whereType<ApprovalRequestEvent>(), hasLength(1));
      expect(shell.sandboxes, [isNull]);
    });

    test("a segment the rule does not match keeps the run confined", () async {
      final client = FakeLlmClient([
        [bashCall("podman ps && touch x")],
        [finish],
      ]);
      await agentOver(
        client,
        permissions: [unconfinedPodman],
      ).run(userMessage("go")).toList();
      expect(shell.sandboxes.single, isA<CommandSandbox>());
    });

    test("a rule's writes reach only the commands it matches", () async {
      final client = FakeLlmClient([
        [bashCall("make all")],
        [bashCall("touch x")],
        [finish],
      ]);
      await agentOver(
        client,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "make *",
            writes: ["/opt/out"],
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.sandboxes[0]!.extraWrites, contains("/opt/out"));
      expect(shell.sandboxes[1]!.extraWrites, isNot(contains("/opt/out")));
    });

    test("a network rule gives its command the network", () async {
      final client = FakeLlmClient([
        [bashCall("git push origin main")],
        [bashCall("git status")],
        [finish],
      ]);
      await agentOver(
        client,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git push *",
            network: true,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(shell.sandboxes[0]!.network, isTrue);
      expect(shell.sandboxes[1]!.network, isFalse);
    });

    test("a network rule covers the exit the model asks for", () async {
      final classifier = FakeClassifier();
      final client = FakeLlmClient([
        [
          bashCall("git push origin main", extra: {"network": true}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        classifier: classifier,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git push *",
            network: true,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(classifier.classified, isEmpty);
      expect(shell.sandboxes.single!.network, isTrue);
      expect(results(events).decidedBy, PermissionSource.sandbox);
    });

    test("a network rule still shows the exit on the banner", () async {
      final events = await agentOver(
        FakeLlmClient([
          [
            bashCall("git push origin main", extra: {"network": true}),
          ],
          [finish],
        ]),
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.alwaysAllowProject],
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git push *",
            decision: PermissionDecision.ask,
            network: true,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(
        events.whereType<ApprovalRequestEvent>().single.approval.network,
        isTrue,
      );
      expect(shell.sandboxes.single!.network, isTrue);
    });

    test(
      "a segment the network rule does not match keeps the run offline",
      () async {
        final client = FakeLlmClient([
          [bashCall("git push origin main && curl example.com")],
          [finish],
        ]);
        await agentOver(
          client,
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "git push *",
              network: true,
            ),
          ],
        ).run(userMessage("go")).toList();
        expect(shell.sandboxes.single!.network, isFalse);
      },
    );

    test(
      "a ~ the user typed is their home by the time the sandbox reads it",
      () async {
        final client = FakeLlmClient([
          [bashCall("podman ps")],
          [finish],
        ]);
        await agentOver(
          client,
          writableDirs: ["~/.cache/x"],
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "podman *",
              writes: ["~/.local/share"],
            ),
          ],
        ).run(userMessage("go")).toList();
        expect(
          shell.sandboxes.single!.extraWrites,
          containsAll(["/home/u/.cache/x", "/home/u/.local/share"]),
        );
        expect(
          shell.sandboxes.single!.extraWrites.where((w) => w.startsWith("~")),
          isEmpty,
        );
      },
    );

    test("rules saved while a turn runs reach its next command", () async {
      final client = FakeLlmClient([
        [bashCall("podman ps")],
        [bashCall("podman ps 2>&1 | head -3")],
        [finish],
      ]);
      final agent = agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
      );
      final events = <AgentEvent>[];
      await for (final event in agent.run(userMessage("go"))) {
        events.add(event);
        // The user adds the rule from settings once the first banner is up.
        if (event is ApprovalRequestEvent) {
          liveRules.add(
            const PermissionRule(
              tool: "bash",
              pattern: "{podman,toolbox} *",
              decision: PermissionDecision.allow,
            ),
          );
        }
      }
      expect(
        events.whereType<ApprovalRequestEvent>(),
        hasLength(1),
        reason:
            "the second call reads the saved rule; its redirect and "
            "read-only pipe change nothing",
      );
      expect(shell.ran, ["podman ps", "podman ps 2>&1 | head -3"]);
    });
  });

  test("a mode changed while a turn runs decides its next command", () async {
    final client = FakeLlmClient([
      [bashCall("make")],
      [bashCall("make install")],
      [finish],
    ]);
    liveMode = ApproveMode.ask;
    // Pinned to nothing, as a top-level turn is: the chat's mode is read live.
    final agent = agentOver(client, approveMode: null);
    final events = <AgentEvent>[];
    await for (final event in agent.run(userMessage("go"))) {
      events.add(event);
      // The user switches the chat to never once the first banner is up.
      if (event is ApprovalRequestEvent) liveMode = ApproveMode.never;
    }
    expect(events.whereType<ApprovalRequestEvent>(), hasLength(1));
    expect(shell.ran, ["make", "make install"]);
  });

  test("a turn that keeps its own mode is not moved by the chat's", () async {
    final client = FakeLlmClient([
      [bashCall("make")],
      [finish],
    ]);
    liveMode = ApproveMode.ask;
    final events = await agentOver(
      client,
      approveMode: ApproveMode.never,
    ).run(userMessage("go")).toList();
    expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
    expect(shell.ran, ["make"]);
  });

  group("leaving the sandbox", () {
    LlmCompletion unsandboxed(String command) =>
        bashCall(command, extra: {"unsandboxed": true});

    test("is asked about, and runs outside the sandbox once allowed", () async {
      final client = FakeLlmClient([
        [unsandboxed("podman ps")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
      ).run(userMessage("go")).toList();
      final approval = events.whereType<ApprovalRequestEvent>().single.approval;
      expect(approval.unsandboxed, isTrue);
      expect(approval.argumentsText, "podman ps");
      expect(shell.sandboxes, [isNull]);
    });

    String resultOf(List<AgentEvent> events) {
      final result = events.whereType<ToolResultEvent>().single.result;
      return result.exceptionInfo ?? result.output;
    }

    test("the classifier's sandbox verdict tells the agent to run it "
        "sandboxed", () async {
      final client = FakeLlmClient([
        [unsandboxed("uv run pytest")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        classifier: FakeClassifier(decision: ClassifierVerdict.sandbox),
      ).run(userMessage("go")).toList();
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      expect(shell.ran, isEmpty);
      expect(resultOf(events), contains("without `unsandboxed`"));
    });

    test(
      "the classifier's deny of it is a deny, not a sandbox rerun",
      () async {
        final client = FakeLlmClient([
          [unsandboxed("rm -rf /")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.auto,
          classifier: FakeClassifier(decision: ClassifierVerdict.deny),
        ).run(userMessage("go")).toList();
        expect(shell.ran, isEmpty);
        expect(resultOf(events), contains("dangerous"));
        expect(resultOf(events), isNot(contains("without `unsandboxed`")));
      },
    );

    test(
      "what the sandbox refused an earlier call reaches the classifier",
      () async {
        final classifier = FakeClassifier();
        final client = FakeLlmClient([
          [bashCall("make install", id: "call-1")],
          [
            bashCall(
              "make install",
              id: "call-2",
              extra: {"unsandboxed": true},
            ),
          ],
          [finish],
        ]);
        await agentOver(
          client,
          approveMode: ApproveMode.auto,
          classifier: classifier,
          respond: (_) => const ShellResult(
            returnCode: 2,
            output: "Operation not permitted",
            violations: ["/usr/local/bin/tool"],
          ),
        ).run(userMessage("go")).toList();
        expect(classifier.requests.last!.calls.single.refused, [
          "/usr/local/bin/tool",
        ]);
      },
    );

    test("an allow rule does not cover it; a no-sandbox rule does", () async {
      const allowPodman = PermissionRule(
        tool: "bash",
        pattern: "podman *",
        decision: PermissionDecision.allow,
      );
      final client = FakeLlmClient([
        [unsandboxed("podman ps")],
        [finish],
      ]);
      var events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.allow],
        permissions: [allowPodman],
      ).run(userMessage("go")).toList();
      expect(
        events.whereType<ApprovalRequestEvent>(),
        hasLength(1),
        reason: "allowing a command is not allowing it out of the sandbox",
      );

      final again = FakeLlmClient([
        [unsandboxed("podman ps 2>&1 | head")],
        [finish],
      ]);
      events = await agentOver(
        again,
        approveMode: ApproveMode.ask,
        permissions: [
          allowPodman,
          const PermissionRule(
            tool: "bash",
            pattern: "podman *",
            unconfined: true,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      expect(shell.sandboxes, [isNull]);
    });

    test("auto mode asks the classifier first", () async {
      final classifier = FakeClassifier();
      final client = FakeLlmClient([
        [unsandboxed("podman ps")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("go")).toList();
      expect(classifier.classified, hasLength(1));
      expect(
        events.whereType<ApprovalRequestEvent>(),
        isEmpty,
        reason: "the classifier allowed it",
      );
      expect(shell.sandboxes, [isNull]);
    });

    test("never mode refuses it without a rule", () async {
      final client = FakeLlmClient([
        [unsandboxed("podman ps")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.never,
      ).run(userMessage("go")).toList();
      expect(
        shell.ran,
        isEmpty,
        reason: "the sandbox is the one guard an unwatched turn has",
      );
      expect(results(events).exceptionInfo, contains("approval"));
    });

    test("Always writes a no-sandbox rule for the command's words", () async {
      final client = FakeLlmClient([
        [unsandboxed("podman ps")],
        [unsandboxed("podman ps -a")],
        [finish],
      ]);
      final events = await agentOver(
        client,
        approveMode: ApproveMode.ask,
        approvals: [ApprovalResponse.alwaysAllowChat, ApprovalResponse.allow],
      ).run(userMessage("go")).toList();
      expect(liveRules.single.pattern, "podman ps *");
      expect(liveRules.single.unconfined, isTrue);
      expect(
        liveRules.single.decision,
        isNull,
        reason: "the asking stays with whatever already decides it",
      );
      // The second call's way out is covered; the command itself is still
      // the mode's to ask about.
      final approvals = events.whereType<ApprovalRequestEvent>().toList();
      expect(approvals, hasLength(2));
      expect(approvals.last.approval.unsandboxed, isFalse);
      expect(shell.sandboxes, [isNull, isNull]);
    });

    group("steers toward add_directory", () {
      /// A repository outside the workspaces, with a directory inside it the
      /// commands `cd` to: the grant is asked for the repository's root.
      late String repo;
      setUp(() {
        final dir = Directory.systemTemp.createTempSync("grant-nudge-test");
        addTearDown(() => dir.deleteSync(recursive: true));
        repo = dir.path;
        Directory(p.join(repo, ".git")).createSync();
        Directory(p.join(repo, "lib")).createSync();
      });

      List<String> notesOf(List<AgentEvent> events) => [
        for (final event in events.whereType<ToolResultEvent>())
          ...event.result.notes,
      ];

      test("after the sandbox refuses a write in a folder outside", () async {
        final denied = p.join(repo, "lib", "new.dart");
        final client = FakeLlmClient([
          [bashCall("touch $denied")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          // What the shell reports of a run the sandbox refused a write.
          respond: (_) => ShellResult(
            returnCode: 1,
            output: "touch: $denied: Operation not permitted",
            violations: [denied],
          ),
        ).run(userMessage("go")).toList();
        expect(shell.sandboxes.single, isNotNull);
        expect(results(events).violations, [
          denied,
        ], reason: "the model is told the failure was the sandbox's");
        final note = notesOf(events).single;
        expect(note, contains("`add_directory` with $repo once"));
      });

      test("not after a command that only failed there", () async {
        final client = FakeLlmClient([
          [bashCall("cd $repo && grep -r nothing-here lib")],
          [bashCall("cd $repo && false")],
          [bashCall("cd $repo && flutter test")],
          [finish],
        ]);
        final outputs = ["", "", "Some tests failed."];
        final events = await agentOver(
          client,
          respond: (_) =>
              ShellResult(returnCode: 1, output: outputs.removeAt(0)),
        ).run(userMessage("go")).toList();
        expect(shell.sandboxes, everyElement(isNotNull));
        expect(events.whereType<ToolResultEvent>(), hasLength(3));
        expect(notesOf(events), isEmpty);
        expect(
          events.whereType<ToolResultEvent>().expand(
            (e) => e.result.violations,
          ),
          isEmpty,
        );
      });

      test("on the second unsandboxed request for one folder, not the "
          "first", () async {
        final client = FakeLlmClient([
          [unsandboxed("cd $repo && git add .")],
          [unsandboxed("cd $repo && git commit -m wip")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.never,
        ).run(userMessage("go")).toList();
        final results = events.whereType<ToolResultEvent>().toList();
        expect(results.first.result.notes, isEmpty);
        expect(
          results.last.result.notes.single,
          contains("`add_directory` with $repo once"),
        );
      });

      test("not after the user said no to the banner", () async {
        final client = FakeLlmClient([
          [unsandboxed("cd $repo && git add .")],
          [unsandboxed("cd $repo && git commit -m wip")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.ask,
          approvals: [ApprovalResponse.deny, ApprovalResponse.deny],
        ).run(userMessage("go")).toList();
        expect(events.whereType<ApprovalRequestEvent>(), hasLength(2));
        expect(notesOf(events), isEmpty);
      });

      test("not where add_directory is not offered", () async {
        final client = FakeLlmClient([
          [unsandboxed("cd $repo && git add .")],
          [unsandboxed("cd $repo && git commit -m wip")],
          [finish],
        ]);
        final events = await agentOver(
          client,
          approveMode: ApproveMode.never,
          caps: const AgentCapabilities(
            commands: true,
            webSearch: false,
            ask: false,
            task: false,
            artifact: false,
            createSkill: false,
            media: true,
          ),
        ).run(userMessage("go")).toList();
        expect(events.whereType<ToolResultEvent>(), hasLength(2));
        expect(notesOf(events), isEmpty);
      });
    });

    test("is offered only where a sandbox is enforced, and a sub-agent is "
        "offered the network alone", () {
      List<String> offers(ToolOffer offer) => [
        for (final exit in SandboxExit.values)
          if ((BashTool(offer).schema["properties"] as Map).containsKey(
            exit.name,
          ))
            exit.name,
      ];
      expect(offers(const ToolOffer(sandboxed: true)), [
        "network",
        "unsandboxed",
      ]);
      expect(offers(const ToolOffer()), isEmpty);
      expect(offers(const ToolOffer(sandboxed: true, oneShot: true)), [
        "network",
      ]);
    });

    test("the machine's temp folders reach the sandbox", () async {
      final client = FakeLlmClient([
        [bashCall("python3 build.py")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.never,
      ).run(userMessage("go")).toList();
      // Granted by the gate, into the sandbox's own write set, so whatever
      // reads a `CommandSandbox` sees every folder the command could write.
      expect(
        shell.sandboxes.single!.extraWrites,
        containsAll(await systemTemps()),
      );
    });

    test("a grant switched off is not in the sandbox", () async {
      final client = FakeLlmClient([
        [bashCall("python3 build.py")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.never,
        grants: {},
      ).run(userMessage("go")).toList();
      expect(
        shell.sandboxes.single!.extraWrites,
        isNot(containsAll(await systemTemps())),
      );
    }, skip: Platform.isWindows ? "no temp folders are granted there" : null);

    test("a repository a command works in has its .git granted", () async {
      final repo = folder("repo");
      Directory(p.join(repo, ".git")).createSync();
      final client = FakeLlmClient([
        [bashCall("git -C $repo commit -m wip")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.never,
      ).run(userMessage("go")).toList();
      expect(
        shell.sandboxes.single!.extraWrites,
        contains(p.join(repo, ".git")),
      );
      expect(shell.sandboxes.single!.extraWrites, isNot(contains(repo)));
    });

    test("the turn's writableDirs reach the sandbox while they are folders "
        "on disk", () async {
      final repo = folder("repo");
      final logs = folder("logs");
      final gone = p.join(logs, "gone");
      final client = FakeLlmClient([
        [bashCall("python3 build.py")],
        [finish],
      ]);
      await agentOver(
        client,
        approveMode: ApproveMode.never,
        writableDirs: [repo, gone, p.join(repo, "missing.txt"), logs],
      ).run(userMessage("go")).toList();
      // The project's workspace, then the persisted grants that are still
      // folders, ahead of the toolchain caches this machine happens to have.
      expect(shell.sandboxes.single!.extraWrites.take(3), [
        p.dirname(p.dirname(workspaceDir)),
        repo,
        logs,
      ]);
    });
  });

  group("a sandboxed command, in auto mode", () {
    const denyRm = PermissionRule(
      tool: "bash",
      pattern: "rm *",
      decision: PermissionDecision.deny,
    );

    late FakeClassifier classifier;
    setUp(() => classifier = FakeClassifier(decision: ClassifierVerdict.deny));

    Future<List<AgentEvent>> run(
      String command, {
      List<PermissionRule> permissions = const [],
      List<ApprovalResponse> approvals = const [],
    }) => agentOver(
      FakeLlmClient([
        [bashCall(command)],
        [finish],
      ]),
      approveMode: ApproveMode.auto,
      classifier: classifier,
      permissions: permissions,
      approvals: approvals,
    ).run(userMessage("go")).toList();

    test("runs unjudged, whatever it looks like", () async {
      for (final command in [
        "python3 build.py",
        r"for f in *.dart; do sed -n '1,5p' $f > $B/$f; done",
        "git reset --hard",
        "HOME=/tmp/x make `uname`",
        'echo "unclosed',
      ]) {
        final events = await run(command);
        expect(shell.ran, [command]);
        expect(shell.sandboxes.single!.network, isFalse, reason: command);
        expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      }
      expect(classifier.classified, isEmpty);
    });

    test("is one on a phone too, the OS holding the whole app", () async {
      final events = await agentOver(
        FakeLlmClient([
          [bashCall("apk add ripgrep")],
          [bashCall(r"rm -rf $DIR")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        sandboxed: false,
        guestRoot: "/root",
        classifier: classifier,
        permissions: [denyRm],
      ).run(userMessage("go")).toList();
      expect(shell.ran, ["apk add ripgrep"]);
      expect(results(events).decidedBy, PermissionSource.sandbox);
      expect(results(events, which: 1).exceptionInfo, contains("deny rule"));
      expect(classifier.classified, isEmpty);
    });

    test("has its fetches held to the webfetch rules on a phone", () async {
      Future<List<AgentEvent>> fetch(
        String command,
        PermissionDecision decision, {
        bool phone = true,
      }) => agentOver(
        FakeLlmClient([
          [bashCall(command)],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        sandboxed: !phone,
        guestRoot: phone ? "/root" : null,
        classifier: classifier,
        approvals: [ApprovalResponse.deny],
        permissions: [
          PermissionRule(
            tool: "webfetch",
            pattern: "example.com",
            decision: decision,
          ),
        ],
      ).run(userMessage("go")).toList();

      for (final command in [
        "curl https://example.com",
        "make && curl https://example.com",
        "curl https://dart.dev https://example.com",
        r"for i in 1 2; do curl https://example.com/$i; done",
        r"curl $URL",
      ]) {
        final denied = await fetch(command, PermissionDecision.deny);
        expect(results(denied).exceptionInfo, contains("rule"));
        expect(denied.whereType<ApprovalRequestEvent>(), isEmpty);
        expect(shell.ran, isEmpty, reason: command);
        final asked = await fetch(command, PermissionDecision.ask);
        expect(
          asked.whereType<ApprovalRequestEvent>(),
          hasLength(1),
          reason: command,
        );
        expect(shell.ran, isEmpty, reason: command);
      }

      await fetch("make && curl https://dart.dev", PermissionDecision.deny);
      expect(shell.ran, hasLength(1));
      // No network to reach the host through.
      await fetch(r"curl $URL", PermissionDecision.deny, phone: false);
      expect(shell.ran, hasLength(1));
    });

    test("a deny rule that could match what it cannot read refuses", () async {
      for (final command in [
        r"rm -rf build > $B/log",
        r"rm -rf $DIR",
        r"for f in *; do rm $f; done",
        r"echo $(rm -rf build)",
        r"$TOOL -rf build",
        'rm -rf "build',
      ]) {
        final events = await run(command, permissions: [denyRm]);
        expect(shell.ran, isEmpty, reason: command);
        expect(
          results(events).exceptionInfo,
          contains("deny rule"),
          reason: command,
        );
      }
    });

    test("a deny rule holds back nothing it could not match", () async {
      for (final command in [
        r"cat notes.txt > $B/out.txt",
        r"for f in *; do head $f; done",
        r"OUT=$B make",
      ]) {
        await run(command, permissions: [denyRm]);
        expect(shell.ran, [command]);
      }
    });

    test("an ask rule raises the banner, where it can read the command and "
        "where it cannot", () async {
      for (final command in ["git commit -m wip", r"git commit -m $MESSAGE"]) {
        final events = await run(
          command,
          approvals: [ApprovalResponse.deny],
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "git commit *",
              decision: PermissionDecision.ask,
            ),
          ],
        );
        expect(events.whereType<ApprovalRequestEvent>(), hasLength(1));
        expect(shell.ran, isEmpty);
      }
      expect(classifier.classified, isEmpty);
    });
  });

  test("an ask rule waits for nobody where the mode never asks", () async {
    for (final command in ["git push", r"git push $REMOTE"]) {
      final events = await agentOver(
        FakeLlmClient([
          [bashCall(command)],
          [finish],
        ]),
        approveMode: ApproveMode.never,
        permissions: [
          const PermissionRule(
            tool: "bash",
            pattern: "git push *",
            decision: PermissionDecision.ask,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      expect(results(events).decidedBy, PermissionSource.mode);
      expect(shell.ran, [command]);
    }
  });

  group("asking for the network", () {
    LlmCompletion networked(String command) =>
        bashCall(command, extra: {"network": true});

    test("is judged, and runs confined but for it", () async {
      final classifier = FakeClassifier();
      final events = await agentOver(
        FakeLlmClient([
          [networked("flutter pub get")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("go")).toList();
      expect(classifier.exits, [SandboxExit.network]);
      expect(results(events).decidedBy, PermissionSource.classifier);
      expect(shell.sandboxes.single!.network, isTrue);
      expect(shell.sandboxes.single!.workspace, workspaceDir);
    });

    test("a verdict that the sandbox can run it says so", () async {
      final events = await agentOver(
        FakeLlmClient([
          [networked("make")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: FakeClassifier(decision: ClassifierVerdict.sandbox),
      ).run(userMessage("go")).toList();
      expect(shell.ran, isEmpty);
      expect(results(events).exceptionInfo, contains("without `network`"));
    });

    test("an Always answer covers the next one", () async {
      final events = await agentOver(
        FakeLlmClient([
          [networked("git push origin main")],
          [networked("git push origin main")],
          [finish],
        ]),
        approveMode: ApproveMode.auto,
        classifier: FakeClassifier(decision: ClassifierVerdict.ask),
        approvals: [ApprovalResponse.alwaysAllowChat],
      ).run(userMessage("go")).toList();
      final asked = events.whereType<ApprovalRequestEvent>().single.approval;
      expect(asked.network, isTrue);
      expect(asked.unsandboxed, isFalse);
      expect(
        [for (final sandbox in shell.sandboxes) sandbox!.network],
        [true, true],
      );
    });
  });

  group("the work folders, as the model is told them", () {
    String told(FakeLlmClient client) => client.sent.first
        .where((m) => m.role == LlmRole.system)
        .map((m) => m.text)
        .join("\n");

    test("a turn under the sandbox names its writable folders", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      final repo = folder("repo");
      await agentOver(
        client,
        writableDirs: [repo],
      ).run(userMessage("go")).toList();
      expect(told(client), contains("## Work folders"));
      expect(told(client), contains("- $repo"));
    });

    test("a turn with the sandbox off names none, there being nothing to "
        "stay inside", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        writableDirs: ["/home/u/repo"],
        sandboxed: false,
      ).run(userMessage("go")).toList();
      expect(told(client), isNot(contains("## Work folders")));
    });

    test("the project folder is named apart from the work folders", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      final repo = folder("repo");
      await agentOver(
        client,
        writableDirs: [repo],
        projectFolder: RepositoryFolder(repo),
      ).run(userMessage("go")).toList();
      expect(told(client), contains("## Project folder"));
      expect(told(client), isNot(contains("- $repo")));
    });

    test("a project folder the turn is not granted is not named", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        projectFolder: RepositoryFolder(folder("repo")),
      ).run(userMessage("go")).toList();
      expect(told(client), isNot(contains("## Project folder")));
    });
  });
}

/// A stub helper so the gate is on, without a kernel in the loop.
class _StubHelper implements SandboxHelper {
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
