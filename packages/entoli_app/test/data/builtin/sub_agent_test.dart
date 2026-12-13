import "dart:async";
import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/delegation.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/room/sub_agent_rooms.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/store/file_chat_store.dart";

import "../../harness.dart";
import "builtin_fakes.dart";

/// Sub-agents as the app runs them: the real backend, repository and rooms
/// over a chat on disk, with only the model and the shell faked. Each runs in
/// a `ChatRoom` of its own over `subagents/<id>.jsonl`.
void main() {
  const chatId = "chat-1";
  final chat = ConversationRef.chat(chatId);
  late AppConfig config;
  late FakeLlmClient client;
  late FakeShell shell;
  late BuiltinBackend backend;
  late ChatRepository repo;
  late SubAgentRooms rooms;
  late List<String> opened;

  /// Everything wired the way `AppSession` wires it, over [turns].
  Future<void> wire(
    List<List<LlmChunk>> turns, {
    ShellResult Function(String)? respond,
    List<PromptDocument> agents = const [],
  }) async {
    config = tempConfig("agent_chat_subagents_");
    client = FakeLlmClient(turns);
    shell = FakeShell(respond ?? (_) => ok(""));
    opened = [];
    final store = FileChatStore(config);
    final library = PromptLibrary([
      for (final name in ["athena", "general"])
        PromptDocument.parse(CompletionKind.agent, name, "You help."),
      ...agents,
    ]);
    backend = BuiltinBackend(
      config: config,
      shell: shell,
      webSearch: FakeWebSearch(),
      store: store,
      registry: LlmRegistry(
        endpoints: () => [
          FakeProvider(
            const LlmProviderConfig(
              id: "fake",
              api: LlmApi.openai,
              baseUrl: "https://example.test/v1",
              defaultModelId: "fake-model",
            ),
            (_, _) => client,
          ),
        ],
        lookupEnv: (_) => null,
        lookupKey: (_) => null,
      ),
      delegation: (ref, {required project, required conversation}) => rooms
          .delegationFor(ref, project: project, conversation: conversation),
    )..setLibrary(null, library);
    repo = ChatRepository(
      store,
      backend,
      () => AppSettings(
        defaultProviderId: "fake",
        defaultModelId: "fake-model",
        approveMode: ApproveMode.never,
      ),
      config,
      libraryFor: (_) => library,
    );
    rooms = SubAgentRooms(repo, openChat: opened.add);
    await store.saveState(makeState(chatId));
    addTearDown(() async {
      for (final hold in client.holds.values) {
        if (!hold.isCompleted) hold.complete();
      }
      await rooms.closeChat(chatId);
      await backend.shutdown();
    });
  }

  /// What the chat's turn hands work to.
  Delegation delegation({
    ConversationRef? ref,
    List<Message> conversation = const [],
  }) => rooms.delegationFor(
    ref ?? chat,
    project: null,
    conversation: conversation,
  );

  Future<List<Message>> transcript(String id) async =>
      replay(await repo.subAgentRecords(chatId, id));

  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime.utc(2026),
    parts: [MessagePart.text(text: text)],
  );

  /// Every text the model was shown on its [call]th call.
  List<String> shown(int call) => [for (final m in client.sent[call]) m.text];

  List<String> toolsOn(int call) => [
    for (final tool in client.calls[call].tools) tool.name,
  ];

  /// Completes once [id] is listed as at work in the chat.
  Future<void> working(String id) {
    final running = rooms.of(chatId).running;
    final listed = Completer<void>();
    void check() {
      if (running.value.any((r) => r.id == id) && !listed.isCompleted) {
        listed.complete();
      }
    }

    running.addListener(check);
    check();
    return listed.future.whenComplete(() => running.removeListener(check));
  }

  const settings = TurnSettings(
    model: "fake-model",
    provider: "fake",
    approveMode: ApproveMode.never,
  );

  group("a sub-agent's conversation", () {
    test("answers its task, and is kept under its id: the ask named after "
        "the call, then the reply in its own name", () async {
      await wire([
        [saidOnly("three files")],
      ]);

      final result = await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "count files",
      );

      expect(result.returnCode, 0);
      expect(result.output, "three files");
      expect(File(config.subAgentFile(chatId, "s1")).existsSync(), isTrue);
      final messages = await transcript("s1");
      expect(messages.first.id, "s1");
      expect(messages.first.addressees, ["@general"]);
      expect(messages.last.author, "@general");
      expect(messages.last.plainText, "three files");
    });

    test("an agent the library does not hold runs as general", () async {
      await wire([
        [saidOnly("done")],
      ]);

      await delegation().start(id: "s1", agent: "nobody", prompt: "look");

      expect((await transcript("s1")).last.author, "@general");
    });

    test("an empty answer is a failure", () async {
      await wire([
        [saidOnly("")],
      ]);

      final result = await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "look",
      );

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("no output"));
    });

    test("is offered messaging its parent, and no task, session or "
        "question: sub-agents do not nest", () async {
      await wire([
        [saidOnly("done")],
      ]);

      await delegation().start(id: "s1", agent: "general", prompt: "look");

      final tools = toolsOn(0);
      expect(tools, contains("send_message"));
      expect(tools, isNot(contains("task")));
      expect(tools, isNot(contains("start_session")));
      expect(tools, isNot(contains("ask_user")));
    });

    test("can message nobody but its parent", () async {
      await wire([
        [saidOnly("one")],
        [saidOnly("two")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await delegation().start(id: "s2", agent: "general", prompt: "look");

      final result = await delegation(
        ref: const ConversationRef.subAgent(chatId, "s2"),
      ).message("s1", "hi", callId: "m1");

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains('only "parent"'));
    });

    test("runs under its agent's own tools", () async {
      await wire(
        [
          [bashCall("ls | grep x", id: "c1")],
          [bashCall("rm -rf src", id: "c2")],
          [saidOnly("done")],
        ],
        respond: (_) => ok("found"),
        agents: [
          PromptDocument.parse(
            CompletionKind.agent,
            "looker",
            "---\ntools: read, bash(readonly)\n---\nYou look.",
          ),
        ],
      );

      await delegation().start(id: "s1", agent: "looker", prompt: "look");

      expect(toolsOn(0), ["read", "bash", "send_message"]);
      expect(shell.ran, ["ls | grep x"]);
      final results = [
        for (final m in client.sent.last)
          if (m.role == LlmRole.tool) m.text,
      ];
      expect(results.last, contains("read-only"));
    });
  });

  group("carrying one on", () {
    test("a message to an idle one is the next exchange in the transcript "
        "it already has", () async {
      await wire([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      final d = delegation();
      await d.start(id: "s1", agent: "general", prompt: "count files");

      final result = await d.message(
        "s1",
        "and the directories?",
        callId: "m1",
      );

      expect(result.output, "two directories");
      expect(
        shown(1),
        containsAllInOrder([
          contains("count files"),
          contains("three files"),
          contains("and the directories?"),
        ]),
      );
      final messages = await transcript("s1");
      expect(messages, hasLength(4));
      expect(messages[2].id, "m1", reason: "the ask is named for its call");
    });

    test("a message to an id that never ran fails, naming those that "
        "did", () async {
      await wire([
        [saidOnly("done")],
      ]);
      final d = delegation();
      await d.start(id: "s1", agent: "general", prompt: "look");

      final result = await d.message("s9", "hello", callId: "m1");

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("No sub-agent is called s9"));
      expect(result.exceptionInfo, contains("s1"));
    });

    test("one whose room is gone is found again by its transcript", () async {
      await wire([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "count");
      await rooms.closeChat(chatId);

      final result = await delegation().message(
        "s1",
        "and the directories?",
        callId: "m1",
      );

      expect(result.output, "two directories");
      expect(shown(1), contains(contains("three files")));
    });

    test("a message to one at work is said to it, and its answer comes back "
        "as a report", () async {
      await wire([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      final hold = client.holds[0] = Completer<void>();
      final reports = repo
          .inboxOf(chat)
          .posted
          .where((r) => r is SubAgentReport)
          .cast<SubAgentReport>()
          .take(2)
          .toList();
      final d = delegation();
      await d.start(
        id: "s1",
        agent: "general",
        prompt: "count files",
        background: true,
      );
      await working("s1");

      final result = await d.message("s1", "also the dirs", callId: "m1");
      hold.complete();

      expect(result.returnCode, 0);
      expect(result.output, contains("is working"));
      final [first, second] = await reports;
      expect((first.callId, first.output), ("s1", "three files"));
      expect((second.callId, second.output), ("m1", "two directories"));
      expect(shown(1), contains(contains("also the dirs")));
    });
  });

  group("in the background", () {
    test("its call is answered at once, its answer posted to the chat's "
        "inbox, and the chat opened to hear it", () async {
      await wire([
        [saidOnly("all green")],
      ]);
      final posted = repo.inboxOf(chat).posted.first;

      final result = await delegation().start(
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
      expect(report.notification, contains("all green"));
      expect(opened, [chatId]);
    });

    test("one stopped is posted with nothing to wake the chat with", () async {
      await wire([
        [saidOnly("never")],
      ]);
      client.silences.add(0);
      final posted = repo.inboxOf(chat).posted.first;
      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "watch the logs",
        background: true,
      );
      await working("s1");

      await rooms.of(chatId).stop("s1");

      final report = await posted as SubAgentReport;
      expect(report.stopped, isTrue);
      expect(report.notification, isNull);
      expect(rooms.of(chatId).running.value, isEmpty);
    });
  });

  test("a sub-agent's message to its parent reaches the parent's inbox while "
      "it works on", () async {
    await wire([
      [sendMessageCall(parentAddress, "which branch?")],
      [saidOnly("done")],
    ]);
    final posted = repo.inboxOf(chat).posted.first;

    final result = await delegation().start(
      id: "s1",
      agent: "general",
      prompt: "fix the build",
    );

    final message = await posted as ParentMessage;
    expect(message.agentId, "s1");
    expect(message.text, "which branch?");
    expect(message.notification, contains("which branch?"));
    expect(result.output, "done");
  });

  test("a fork opens on the parent's conversation up to its question, "
      "and keeps it in its transcript", () async {
    await wire([
      [saidOnly("looks fine")],
    ]);

    await delegation(
      conversation: [
        said("u1", MessageRole.user, "build the app"),
        said("a1", MessageRole.assistant, "built it"),
        said("u2", MessageRole.user, "now check it"),
      ],
    ).start(id: "s1", agent: "general", prompt: "review the build", fork: true);

    expect(
      shown(0),
      containsAllInOrder([
        contains("build the app"),
        contains("built it"),
        contains("now check it"),
        contains("review the build"),
      ]),
    );
    expect([for (final m in await transcript("s1")) m.id].take(4), [
      "u1",
      "a1",
      "u2",
      "s1",
    ]);
  });

  group("carrying on a killed sub-agent", () {
    /// A conversation stopped mid-fan-out: the reply holds a `task` call
    /// whose result never landed, which is what a killed turn leaves.
    List<Message> historyWithPendingTask() => [
      said("u1", MessageRole.user, "count the files"),
      Message(
        id: "a1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026),
        author: "@athena",
        parts: [
          MessagePart.toolCall(
            toolCall: ToolCall(
              id: "task-1",
              name: "task",
              argumentsJson: jsonEncode({
                "agent": "general",
                "prompt": "count",
              }),
            ),
          ),
        ],
      ),
    ];

    /// What a kill leaves of the sub-agent: its ask, and a reply with
    /// something in it and no `turnEnd` closing it.
    Future<void> seedKilledSubAgent(String text) =>
        FileChatStore(config).appendSubAgentRecords(
          chatId,
          "task-1",
          recordsOf([
            Message(
              id: "task-1",
              role: MessageRole.user,
              createdAt: DateTime.utc(2026),
              parts: [MessagePart.text(text: "count")],
              addressees: ["@general"],
            ),
            Message(
              id: "r1",
              role: MessageRole.assistant,
              createdAt: DateTime.utc(2026),
              author: "@general",
              parts: [MessagePart.text(text: text)],
            ),
          ]),
        );

    Future<List<AgentEvent>> resuming() => backend
        .resumeTurn(
          chat,
          participant: "athena",
          history: historyWithPendingTask(),
          settings: settings,
        )
        .toList();

    test("it is carried on with what it had done in front of it, and its "
        "answer reaches the parent", () async {
      await wire([
        [saidOnly("there are three")],
        [saidOnly("done")],
      ]);
      await seedKilledSubAgent("I was halfway through");

      final events = await resuming();

      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "task-1")
          .result;
      expect(result.output, contains("there are three"));
      expect(shown(0), contains(contains("I was halfway through")));
      final answered = client.sent.last.where(
        (m) => m.role == LlmRole.tool && m.toolCallId == "task-1",
      );
      expect(answered.single.text, isNot(contains("interrupted")));
    });

    test("a call that never started keeps the interrupted wording", () async {
      await wire([
        [saidOnly("done")],
      ]);

      final events = await resuming();

      expect(events.whereType<ToolResultEvent>(), isEmpty);
      final answered = client.sent.single.where(
        (m) => m.role == LlmRole.tool && m.toolCallId == "task-1",
      );
      expect(answered.single.text, contains("interrupted"));
    });
  });

  test("a parent's turn waits on its task, its sub-agent listed as at work "
      "meanwhile", () async {
    await wire([
      [taskCall("general", "count files", id: "t1")],
      [saidOnly("three files")],
      [saidOnly("there are three")],
    ]);
    final hold = client.holds[1] = Completer<void>();
    final listed = working("t1");
    final turn = backend
        .sendPrompt(
          chat,
          said("u1", MessageRole.user, "how many files?"),
          participant: "athena",
          settings: settings,
        )
        .toList();

    await listed;
    expect(rooms.of(chatId).running.value.single.prompt, "count files");
    hold.complete();
    final events = await turn;

    final result = events
        .whereType<ToolResultEvent>()
        .singleWhere((e) => e.result.callId == "t1")
        .result;
    expect(result.output, "three files");
    expect(rooms.of(chatId).running.value, isEmpty);
  });
}
