import "dart:async";
import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/app_data.dart";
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
import "package:entoli_core/model/room/background.dart";
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/room/sub_agent_rooms.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/store/file_chat_store.dart";

import "../../harness.dart";
import "../../tracked_disk.dart";
import "builtin_fakes.dart";

/// A chat's room hosted the way `LocalChatHost` hosts one, with nobody
/// watching: what a sub-session runs in.
class _ChatHost implements RoomHost {
  _ChatHost(this._repo, this._rooms, this._chatId, this._states);

  final ChatRepository _repo;
  final SubAgentRooms _rooms;
  final String _chatId;
  final StreamController<ChatViewState> _states;

  @override
  RoomSettings get settings => SoloSettings(_repo.libraryOf);

  @override
  void stateChanged(ChatViewState state) => _states.add(state);

  @override
  void firstSaid(String text) {}

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) async {}

  @override
  void settledDone() {}

  @override
  ChatSubAgents get subAgents => _rooms.of(_chatId);

  @override
  void report(ConversationRef to, BackgroundReport report) =>
      _rooms.report(to, report);
}

/// The sub-sessions' chats, each its room, as the app's controllers hold
/// them.
class _RoomChats implements SessionChats {
  _RoomChats(this._room);

  final ChatRoom Function(String chatId) _room;

  @override
  Future<Answer> ask(String chatId, Message say) => _room(chatId).ask(say);

  @override
  Future<bool> stop(String chatId) async {
    final room = _room(chatId);
    if (!room.state.isRunning) return false;
    await room.abort();
    return true;
  }
}

class _HeldStore = FileChatStore with HeldStateReads;

/// Sub-agents and sub-sessions as the app runs them, with the real backend,
/// repository and rooms over a chat on disk and only the model and shell
/// faked: a sub-agent runs in its own `ChatRoom` over
/// `subagents/<id>.jsonl`, a sub-session in its chat's.
void main() {
  const chatId = "chat-1";
  final chat = ConversationRef.chat(chatId);
  late AppConfig config;
  late FakeLlmClient client;
  late FakeShell shell;
  late BuiltinBackend backend;
  late _HeldStore store;
  late ChatRepository repo;
  late SubAgentRooms rooms;
  late List<String> opened;

  /// The sub-sessions' rooms, by chat id, and every state they show.
  late Map<String, ChatRoom> chats;
  late StreamController<ChatViewState> sessionStates;

  ChatRoom chatRoom(String id) => chats.putIfAbsent(
    id,
    () => ChatRoom(
      ConversationRef.chat(id),
      repo,
      _ChatHost(repo, rooms, id, sessionStates),
    ),
  );

  /// Everything wired the way `AppSession` wires it, over [turns].
  Future<void> wire(
    List<List<LlmChunk>> turns, {
    ShellResult Function(String)? respond,
    List<PromptDocument> agents = const [],
    ApproveMode approveMode = ApproveMode.never,
    int maxInBackground = 8,
    int totalContext = AppSettings.defaultTotalContext,
    int? maxDepth,
  }) async {
    config = tempConfig("agent_chat_subagents_");
    // Its own: work a test leaves running outlives it, and would take a reply
    // scripted for the next test.
    final model = client = FakeLlmClient(turns);
    shell = FakeShell(respond ?? (_) => ok(""));
    opened = [];
    chats = {};
    sessionStates = StreamController.broadcast(sync: true);
    // Filed before the repo's settings are held over the file: a later write
    // to it would replace them.
    if (maxDepth != null) {
      await settingsIn(config).putAll({
        SettingKeys.subAgentMaxDepth: maxDepth,
      }, const SettingAddress.app(SettingsOrigin.here));
    }
    final data = AppData(config);
    store = _HeldStore(config);
    final library = PromptLibrary([
      for (final name in ["athena", "general"])
        PromptDocument.parse(CompletionKind.agent, name, "You help."),
      ...agents,
    ]);
    backend = BuiltinBackend(
      config: config,
      settingsRepo: settingsIn(config),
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
            (_, _) => model,
          ),
        ],
        lookupEnv: (_) => null,
        lookupKey: (_) => null,
      ),
      delegation:
          (
            ref, {
            required project,
            required conversation,
            required compactions,
            required parentChat,
            required participant,
            required omada,
          }) => rooms.delegationFor(
            ref,
            project: project,
            conversation: conversation,
            compactions: compactions,
            parentChat: parentChat,
            participant: participant,
            omada: omada,
            sessions: ChildSessions(
              repo,
              _RoomChats(chatRoom),
              ref.chatId,
              project,
            ),
          ),
    )..setLibrary(null, library);
    repo = ChatRepository(
      store,
      backend,
      withAppSettings(
        data,
        AppSettings(
          defaultProviderId: "fake",
          defaultModelId: "fake-model",
          approveMode: approveMode,
          totalContext: totalContext,
        ),
      ),
      libraryFor: (_) => library,
    );
    rooms = SubAgentRooms(
      repo,
      openChat: opened.add,
      maxInBackground: maxInBackground,
    );
    await store.saveState(makeState(chatId));
    addTearDown(() async {
      for (final hold in client.holds.values) {
        if (!hold.isCompleted) hold.complete();
      }
      await rooms.closeChat(chatId);
      for (final room in chats.values) {
        await room.abort();
        room.dispose();
      }
      await sessionStates.close();
      await backend.shutdown();
    });
  }

  /// What the chat's turn hands work to, as the backend would build it, each
  /// call waited to its answer as a foreground one is.
  _Answered delegation({
    ConversationRef? ref,
    List<Message> conversation = const [],
    String participant = "athena",
    bool omada = false,
  }) => _Answered(
    backend.delegation!(
      ref ?? chat,
      project: null,
      conversation: conversation,
      compactions: const [],
      parentChat: null,
      participant: participant,
      omada: omada,
    ),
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

    test("is offered its parent, sub-agents of its own in the foreground, "
        "and no session or question", () async {
      await wire([
        [saidOnly("done")],
      ]);

      await delegation().start(id: "s1", agent: "general", prompt: "look");

      final tools = toolsOn(0);
      expect(tools, containsAll(["send_message", "task", "stop"]));
      expect(tools, isNot(contains("start_session")));
      expect(tools, isNot(contains("ask_user")));
      final task = client.calls[0].tools.firstWhere((t) => t.name == "task");
      expect(task.schema["properties"], isNot(contains("background")));
    });

    test("nests as deep as Sub-Agent Spawn Max Depth, and no deeper", () async {
      await wire([
        [taskCall("general", "deeper", id: "s2")],
        [sendMessageCall(parentAddress, "halfway")],
        [saidOnly("from below")],
        [saidOnly("from the middle")],
      ], maxDepth: 2);
      final toTheMiddle = repo.inboxOf(chat.child("s1")).posted.first;

      final result = await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "look",
      );

      expect(result.output, "from the middle");
      expect(toolsOn(0), contains("task"));
      expect(toolsOn(1), isNot(contains("task")));
      // The deepest still answers to the one above it.
      expect((await toTheMiddle as ParentMessage).text, "halfway");
      expect((await transcript("s2")).map((m) => m.plainText), [
        "deeper",
        "from below",
      ]);
    });

    test("a sub-agent reaches its own sub-agents, not its siblings", () async {
      await wire([
        [saidOnly("one")],
        [saidOnly("two")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await delegation().start(id: "s2", agent: "general", prompt: "look");

      final result = await delegation(
        ref: chat.child("s2"),
      ).message("s1", "hi", callId: "m1");

      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("No sub-agent is called s1"));
    });

    test("an Omada member's sub-agent stays theirs, and foreground", () async {
      await wire([
        [saidOnly("one")],
      ]);
      final mine = delegation(participant: "general", omada: true);
      final result = await mine.start(
        id: "s1",
        agent: "general",
        prompt: "look",
        background: true,
      );
      expect(result.output, "one");

      final theirs = await delegation(
        participant: "athena",
        omada: true,
      ).message("s1", "hi", callId: "m1");
      expect(theirs.returnCode, -1);
      expect(theirs.exceptionInfo, contains("No sub-agent is called s1"));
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
      expect(
        result.exceptionInfo,
        contains("No sub-agent or sub-session is called s9"),
      );
      expect(result.exceptionInfo, contains("s1"));
    });

    test("a chat a project's deletion took is let go of, its sub-agents "
        "stopped; a draft is not", () async {
      await wire([
        [saidOnly("never heard")],
      ]);
      await repo.createProject("work");
      await repo.moveChat(chatId, "work");
      final heard = repo.changes.listen(rooms.hear);
      addTearDown(heard.cancel);
      final draft = rooms.of("draft-1");
      final hold = client.holds[0] = Completer<void>();
      final asking = client.started.firstWhere((at) => at == 0);
      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "watch",
        background: true,
      );
      await asking;

      await repo.createProject("other");
      final children = rooms.of(chatId);
      expect(children.running.value, hasLength(1));

      // Heard by the registry, which listened first, before this.
      final told = repo.changes.firstWhere(
        (e) => e is ProjectsChanged && e.deleted.isNotEmpty,
      );
      await repo.deleteProject("work");
      await told;
      hold.complete();

      expect(children.running.value, isEmpty);
      expect(rooms.of(chatId), isNot(same(children)));
      expect(rooms.of("draft-1"), same(draft));
    });

    test("one whose room is gone is found again by its transcript, where "
        "the conversation started it", () async {
      await wire([
        [saidOnly("three files")],
        [saidOnly("two directories")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "count");
      await rooms.closeChat(chatId);
      final started = Message(
        id: "a1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026),
        parts: [
          const MessagePart.toolCall(
            toolCall: ToolCall(
              id: "s1",
              name: "task",
              argumentsJson: '{"agent":"general","prompt":"count"}',
            ),
          ),
        ],
      );

      final stranger = await delegation().message("s1", "hi", callId: "m0");
      final result = await delegation(
        conversation: [started],
      ).message("s1", "and the directories?", callId: "m1");

      expect(stranger.exceptionInfo, contains("No sub-agent"));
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

    test("the chat's activity counts a sub-agent while it works", () async {
      await wire([
        [saidOnly("all green")],
      ]);
      final hold = client.holds[0] = Completer<void>();
      final asking = client.started.firstWhere((at) => at == 0);
      final posted = repo.inboxOf(chat).posted.first;

      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "run the tests",
        background: true,
      );
      await asking;

      expect(backend.chatActivities.value[chatId]?.background, 1);
      expect(backend.chatActivities.value[chatId]?.waiting ?? false, isFalse);

      hold.complete();
      await posted;
      await waitFor(
        () => backend.chatActivities.value[chatId] == null,
        what: "the sub-agent's count to clear",
      );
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
    expect(message.id, "s1");
    expect(message.from, "Sub-agent s1 (@general)");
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

  group("sub-agents, sub-sessions and forks alike", () {
    Future<ChatState> startSession({bool fork = false}) =>
        delegation().startSession(title: "docs", prompt: "go", fork: fork);

    /// The reports [count] children post to the chat, in order.
    Future<List<BackgroundReport>> reports(int count) =>
        repo.inboxOf(chat).posted.take(count).toList();

    test(
      "a sub-session is offered what a chat of the user's is, but for "
      "sessions of its own, its `send_message` reaching its parent as well",
      () async {
        await wire([
          [saidOnly("hello")],
          [saidOnly("on it")],
        ]);
        await repo
            .sendPrompt(
              chat,
              said("u1", MessageRole.user, "hi"),
              participant: "athena",
            )
            .toList();
        final reported = reports(1);

        await startSession();
        await reported;

        expect(toolsOn(1), [
          for (final tool in toolsOn(0))
            if (tool != "start_session") tool,
        ]);
        String sendMessageOn(int call) => client.calls[call].tools
            .singleWhere((t) => t.name == "send_message")
            .description;
        expect(sendMessageOn(0), isNot(contains("Another agent started you")));
        expect(sendMessageOn(1), contains("Another agent started you"));
      },
    );

    test("a fork is offered what a fresh one is", () async {
      await wire([
        [saidOnly("fresh agent")],
        [saidOnly("forked agent")],
        [saidOnly("fresh session")],
        [saidOnly("forked session")],
      ]);
      final d = delegation(
        conversation: [said("u1", MessageRole.user, "build the app")],
      );

      await d.start(id: "s1", agent: "general", prompt: "look");
      await d.start(id: "s2", agent: "general", prompt: "look", fork: true);
      final reported = reports(1);
      await startSession();
      await reported;
      final forkReported = reports(1);
      await startSession(fork: true);
      await forkReported;

      expect(toolsOn(1), toolsOn(0), reason: "a forked sub-agent");
      expect(toolsOn(3), toolsOn(2), reason: "a forked sub-session");
    });

    test("a message to a sub-session at work is read at its next step, and "
        "its answer comes back as a report, as a sub-agent's does", () async {
      await wire([
        [saidOnly("one")],
        [saidOnly("two")],
      ]);
      final hold = client.holds[0] = Completer<void>();
      final running = sessionStates.stream.firstWhere((s) => s.isRunning);
      final reported = reports(2);
      final started = await startSession();
      await running;

      final result = await delegation().message(
        started.id,
        "and the changelog",
        callId: "m1",
      );
      hold.complete();

      expect(result.returnCode, 0);
      final [first, second] = [
        for (final report in await reported) report as SessionReport,
      ];
      expect((first.chatId, first.reply), (started.id, "one"));
      expect((second.chatId, second.reply), (started.id, "two"));
      expect(shown(1), contains(contains("and the changelog")));
    });

    test("a sub-session can tell the chat that started it something while "
        "it works, as a sub-agent can", () async {
      await wire([
        [sendMessageCall(parentAddress, "which branch?")],
        [saidOnly("done")],
      ]);
      final posted = repo.inboxOf(chat).posted.first;

      final started = await startSession();

      final message = await posted as ParentMessage;
      expect(message.id, started.id);
      expect(message.from, 'Sub-session ${started.id} ("docs")');
      expect(message.notification, contains("which branch?"));
    });

    test("reports reach a chat in the order they were sent, though the first "
        "waits longer on the disk", () async {
      await wire([]);
      final reported = reports(2);
      final release = store.holdNext();

      for (final text in ["which branch?", "done"]) {
        rooms.report(chat, ParentMessage(from: "docs", id: "s1", text: text));
      }
      await TrackedDisk.atRest();
      release();

      expect(
        [for (final report in await reported) (report as ParentMessage).text],
        ["which branch?", "done"],
      );
    });

    test("`stop` stops a sub-agent or a sub-session at work, and neither "
        "wakes the chat", () async {
      await wire([
        [saidOnly("never")],
        [saidOnly("never")],
      ]);
      client.silences.addAll([0, 1]);
      final reported = reports(2);
      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "watch the logs",
        background: true,
      );
      await working("s1");
      final running = sessionStates.stream.firstWhere((s) => s.isRunning);
      final started = await startSession();
      await running;

      final stopAgent = await delegation().stop("s1");
      final stopSession = await delegation().stop(started.id);

      expect(stopAgent.output, "Stopped sub-agent s1.");
      expect(stopSession.output, "Stopped sub-session ${started.id}.");
      final posted = await reported;
      final agent = posted.whereType<SubAgentReport>().single;
      final session = posted.whereType<SessionReport>().single;
      expect(agent.stopped, isTrue);
      expect(session.end, TurnEnd.aborted);
      expect([agent.notification, session.notification], [null, null]);
    });

    test("`stop` on one that is idle, or that never ran, says so", () async {
      await wire([
        [saidOnly("done")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "look");

      final idle = await delegation().stop("s1");
      final unknown = await delegation().stop("nobody");

      expect(idle.output, "Sub-agent s1 is idle.");
      expect(unknown.returnCode, -1);
      expect(unknown.exceptionInfo, contains("No sub-agent or sub-session"));
    });

    test("a sub-session's turn the chat asked for wakes it; one the user "
        "drove there waits for its next step", () async {
      await wire([
        [saidOnly("started")],
        [saidOnly("shorter now")],
      ]);
      final first = reports(1);
      final started = await startSession();
      final [asked] = await first;
      final second = reports(1);

      await chatRoom(started.id).send("make it shorter");

      final [own] = await second;
      asked as SessionReport;
      own as SessionReport;
      expect((asked.asked, asked.reply), (true, "started"));
      expect(asked.notification, contains("started"));
      expect((own.asked, own.reply), (false, "shorter now"));
      expect(own.notification, isNull);
      expect(own.note, contains("a turn you did not start"));
    });

    test("a sub-session's turn its parent asked for opens the parent to hear "
        "it, after a restart too; a deleted parent hears nothing", () async {
      await wire([
        [saidOnly("started")],
        [saidOnly("carried on")],
        [saidOnly("nobody hears")],
      ]);
      final first = reports(1);
      final started = await startSession();
      await first;
      opened.clear();
      Message asks(String text) => repo.composeUserPrompt(
        fromParentAgent(text),
        sender: MessageSender.parentAgent,
      );

      // Said straight to its room, as nothing that started it is left.
      final told = reports(1);
      await chatRoom(started.id).ask(asks("carry on"));
      final [report] = await told;

      expect((report as SessionReport).asked, isTrue);
      expect(opened, [chatId]);

      opened.clear();
      await repo.deleteChat(chatId);
      await chatRoom(started.id).ask(asks("still there?"));

      expect(opened, isEmpty);
      expect(repo.inboxOf(chat).closed, isTrue);
    });

    test("a parent deleted before this launch is not opened to hear its "
        "sub-session", () async {
      await wire([
        [saidOnly("started")],
        [saidOnly("nobody hears")],
      ]);
      final first = reports(1);
      final started = await startSession();
      await first;
      await TrackedDisk.atRest();
      opened.clear();
      // Gone from the disk, as a run before this one left it.
      await FileChatStore(config).delete(chatId);

      await chatRoom(started.id).ask(
        repo.composeUserPrompt(
          fromParentAgent("still there?"),
          sender: MessageSender.parentAgent,
        ),
      );
      await TrackedDisk.atRest();

      expect(opened, isEmpty);
    });

    test("the user's turn in a sub-session, steered by the chat that started "
        "it, is the chat's to hear", () async {
      await wire([
        [saidOnly("started")],
        // A step after the one held, for the steer to be read at.
        [bashCall("ls", id: "c1")],
        [saidOnly("shorter, and in French")],
      ]);
      final first = reports(1);
      final started = await startSession();
      await first;
      final hold = client.holds[1] = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      final asking = client.started.firstWhere((at) => at == 1);
      final told = reports(1);
      unawaited(chatRoom(started.id).send("make it shorter"));
      await asking;

      await delegation().message(started.id, "in French too", callId: "m1");
      hold.complete();

      final [report] = await told;
      report as SessionReport;
      expect((report.asked, report.reply), (true, "shorter, and in French"));
      expect(report.notification, isNotNull);
    });

    test(
      "a sub-session's wake turn is told as the turn it carries on",
      () async {
        await wire([
          [saidOnly("started")],
          [saidOnly("the job is done")],
          [saidOnly("shorter now")],
          [saidOnly("that job is done too")],
        ]);
        final first = reports(1);
        final started = await startSession();
        await first;
        final room = chatRoom(started.id);
        Future<SessionReport> wokenBy(int jobId) {
          final woke = reports(1);
          repo
              .inboxOf(ConversationRef.chat(started.id))
              .post(
                JobReport(
                  callId: "c$jobId",
                  command: "make",
                  end: JobEnd(jobId: jobId, exitCode: 0, tail: ""),
                ),
              );
          return woke.then((r) => r.single as SessionReport);
        }

        final afterAsked = await wokenBy(1);
        final own = reports(1);
        await room.send("make it shorter");
        await own;
        final afterOwn = await wokenBy(2);

        expect((afterAsked.asked, afterAsked.reply), (true, "the job is done"));
        expect(afterAsked.notification, isNotNull);
        expect(afterOwn.asked, isFalse);
      },
    );
  });

  group("what a parent is told", () {
    test(
      "a message read mid-turn is answered in that turn's report alone",
      () async {
        await wire([
          [bashCall("ls", id: "c1")],
          [saidOnly("files and dirs")],
        ]);
        final hold = client.holds[0] = Completer<void>();
        final posted = <BackgroundReport>[];
        repo.inboxOf(chat).posted.listen(posted.add);
        final first = repo.inboxOf(chat).posted.first;
        final d = delegation();
        await d.start(
          id: "s1",
          agent: "general",
          prompt: "count files",
          background: true,
        );
        await working("s1");

        await d.message("s1", "also the dirs", callId: "m1");
        hold.complete();
        await first;

        expect(shown(1), contains(contains("also the dirs")));
        expect([for (final r in posted) (r as SubAgentReport).callId], ["s1"]);
      },
    );

    test(
      "one stopped before it finished fails, with what it had said",
      () async {
        await wire([
          [saidOnly("halfway")],
        ]);
        final hold = client.holds[0] = Completer<void>();
        final result = delegation().start(
          id: "s1",
          agent: "general",
          prompt: "count files",
        );
        await working("s1");

        await rooms.of(chatId).stop("s1");
        hold.complete();

        final stopped = await result;
        expect(stopped.returnCode, -1);
        expect(
          stopped.exceptionInfo,
          contains("was stopped before it finished"),
        );
      },
    );

    test("reports wake a chat so many times in a row, then wait for the "
        "user", () async {
      const cap = Background.maxWakesInARow;
      await wire([
        for (var i = 0; i <= cap + 1; i++) [saidOnly("heard $i")],
      ]);
      final room = chatRoom(chatId);
      await room.loaded;
      // Resumed a microtask on, outside the synchronous stream's firing.
      Future<void> turnEnds() {
        var ran = false;
        return sessionStates.stream
            .firstWhere((s) {
              ran |= s.isRunning;
              return ran && !s.isRunning;
            })
            .then((_) => Future<void>.microtask(() {}));
      }

      void report(int i) => repo
          .inboxOf(chat)
          .post(
            JobReport(
              callId: "c$i",
              command: "make",
              end: JobEnd(jobId: i, exitCode: 0, tail: ""),
            ),
          );
      for (var i = 1; i < cap; i++) {
        final ended = turnEnds();
        report(i);
        await ended;
      }
      // One more lands while the last allowed wake is speaking.
      final hold = client.holds[cap - 1] = Completer<void>();
      final last = turnEnds();
      report(cap);
      await sessionStates.stream
          .firstWhere((s) => s.isRunning)
          .then((_) => Future<void>.microtask(() {}));
      report(cap + 1);
      hold.complete();
      await last;

      expect(client.calls, hasLength(cap));
      expect(repo.inboxOf(chat).unheard, hasLength(1));
      expect(room.owesAWake, isFalse, reason: "nothing holds it open");

      // Let go and opened again, it counts on from the log.
      chats.remove(chatId)!.dispose();
      final again = chatRoom(chatId);
      await again.loaded;
      await TrackedDisk.atRest();
      expect(client.calls, hasLength(cap));
      expect(again.owesAWake, isFalse);

      final heard = turnEnds().then((_) => turnEnds());
      await again.send("go on");
      await heard;

      expect(client.calls, hasLength(cap + 2));
      expect(again.owesAWake, isFalse);
    });

    test("its approvals are asked in the chat, naming it", () async {
      await wire([
        [bashCall("rm -rf build", id: "c1")],
        [saidOnly("cleaned")],
      ], approveMode: ApproveMode.ask);
      final room = chatRoom(chatId);
      await room.loaded;
      final asked = sessionStates.stream.firstWhere(
        (s) => s.approvals.values.any((list) => list.isNotEmpty),
      );

      final result = delegation().start(
        id: "s1",
        agent: "general",
        prompt: "clean",
      );
      final approval = (await asked).approvals.values.expand((a) => a).single;
      await room.respondApproval(approval.id, ApprovalResponse.allow);

      expect(approval.asker, "@general s1");
      expect((await result).output, "cleaned");
      expect(shell.ran, contains("rm -rf build"));
      expect(room.state.approvals.values.expand((a) => a), isEmpty);
    });
  });

  test("`start_session` is asked for as a command is: denied, no chat is "
      "started", () async {
    await wire([
      [
        fileCall("start_session", {
          "title": "docs",
          "prompt": "write them",
        }, id: "ss1"),
      ],
      [saidOnly("then not")],
    ], approveMode: ApproveMode.ask);
    final room = chatRoom(chatId);
    await room.loaded;
    final asked = sessionStates.stream.firstWhere(
      (s) => s.approvals.values.any((list) => list.isNotEmpty),
    );
    final chatsBefore = (await repo.listChats()).length;

    final sent = room.send("start one");
    final approval = (await asked).approvals.values.expand((a) => a).single;
    await room.respondApproval(approval.id, ApprovalResponse.deny);
    await sent;
    await room.turnDone;

    expect(approval.toolName, "start_session");
    expect(await repo.listChats(), hasLength(chatsBefore));
    expect(client.calls, hasLength(2));
  });

  test("a sub-session runs what its parent says as words, never as a `!` "
      "command", () async {
    await wire([
      [saidOnly("I will not run that")],
    ]);
    final reported = repo.inboxOf(chat).posted.first;

    await delegation().startSession(title: "x", prompt: "!rm -rf src");
    await reported;

    expect(shell.ran, isNot(contains("rm -rf src")));
    expect(shown(0), contains(contains("!rm -rf src")));
  });

  test(
    "the app going away leaves a sub-agent's work open to carry on",
    () async {
      await wire([
        [taskCall("general", "count files", id: "t1")],
        [saidOnly("three")],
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

      await rooms.leave(() => backend.abort(chat));
      hold.complete();
      await turn;

      final records = await repo.subAgentRecords(chatId, "t1");
      expect(endsUnfinished(replay(records), records), isTrue);
    },
  );

  test("a chat whose turn the app's going cut off waiting on a sub-agent "
      "leaves the call open, and Continue carries the sub-agent on", () async {
    await wire([
      [taskCall("general", "count files", id: "t1")],
      [saidOnly("never heard")],
      [saidOnly("three")],
      [saidOnly("There are three.")],
    ]);
    final hold = client.holds[1] = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });
    final room = chatRoom(chatId);
    await room.loaded;
    // Mid-call: its model asked, the answer held.
    final asking = client.started.firstWhere((at) => at == 1);
    unawaited(room.send("how many files?"));
    await asking;

    await rooms.leave(room.interrupt);
    hold.complete();
    await room.turnDone;

    final reply = (await repo.openChat(chatId)).messages.last;
    expect(reply.parts.whereType<ToolCallPart>().map((p) => p.toolCall.id), [
      "t1",
    ]);
    expect(reply.parts.whereType<ToolResultPart>(), isEmpty);

    // A new launch: the registry and the chat's room built again.
    rooms = SubAgentRooms(repo, openChat: opened.add);
    chats.remove(chatId)!.dispose();
    final again = chatRoom(chatId);
    await again.loaded;
    await again.resume();
    await again.turnDone;

    final answered = (await repo.openChat(chatId)).messages
        .expand((m) => m.parts.whereType<ToolResultPart>())
        .single
        .result;
    expect(answered.callId, "t1");
    expect(answered.output, contains("three"));
  });

  test("a turn stopped while its opening is saved closes below it", () async {
    await wire([
      [saidOnly("never said")],
    ]);
    final room = chatRoom(chatId);
    await room.loaded;
    // Marked running as the save begins: stop there.
    final stopping = Completer<void>();
    final sub = sessionStates.stream.listen((s) {
      if (s.isRunning && !stopping.isCompleted) {
        stopping.complete(Future.microtask(room.abort));
      }
    });
    addTearDown(sub.cancel);

    await room.send("hi");
    await stopping.future;
    await room.turnDone;

    final kinds = [
      for (final line in File(
        "${config.chatDir(chatId)}/conv.jsonl",
      ).readAsLinesSync())
        (jsonDecode(line) as Map<String, Object?>)["runtimeType"],
    ];
    expect(kinds.last, "turnEnd");
    expect(client.calls, isEmpty);
  });

  test("a stop held for one say stops its turn alone, as it begins", () async {
    await wire([
      [saidOnly("Answered.")],
      [saidOnly("never asked")],
    ]);
    final room = chatRoom(chatId);
    await room.loaded;
    Message say(String id) => Message(
      id: id,
      role: MessageRole.user,
      createdAt: DateTime.now(),
      parts: [MessagePart.text(text: "say $id")],
    );

    await room.stopAnswering("m2", Stop.abort);
    final first = await room.ask(say("m1"));
    final second = await room.ask(say("m2"));

    expect(first.end, TurnEnd.done);
    expect(second.end, TurnEnd.aborted);
    expect(client.calls, hasLength(1));
    expect(room.heldStops.holds("m2"), isFalse);
  });

  for (final (how, fails, end) in [
    ("gave up", true, (ChatRoom room) async {}),
    ("was stopped", false, (ChatRoom room) => room.abort()),
  ]) {
    test("a report that lands during a turn that $how wakes nobody, and is "
        "heard with the next that does", () async {
      await wire([
        [saidOnly("never said")],
        [saidOnly("Heard it.")],
        [saidOnly("And that.")],
      ]);
      if (fails) {
        client.failures[0] = const LlmException("bad key", statusCode: 401);
      }
      final hold = client.holds[0] = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      final room = chatRoom(chatId);
      await room.loaded;
      final asking = client.started.firstWhere((at) => at == 0);
      unawaited(room.send("hi"));
      await asking;
      SubAgentReport done(String id) => SubAgentReport(
        agentId: id,
        agent: "general",
        callId: id,
        output: "bg done",
      );
      final during = done("w1");
      final ended = room.turnDone;

      repo.inboxOf(chat).post(during);
      await end(room);
      if (!hold.isCompleted) hold.complete();
      await ended;
      await TrackedDisk.atRest();

      expect(client.calls, hasLength(1));
      expect(repo.inboxOf(chat).unheard, [during]);

      final both = client.started.firstWhere((at) => at == 2);
      repo.inboxOf(chat).post(done("w2"));
      await both;
      await room.turnDone;
      expect(repo.inboxOf(chat).unheard, isEmpty);
    });
  }

  test("a chat whose turn gave up is still woken by a report", () async {
    await wire([
      [saidOnly("never said")],
      [saidOnly("Heard it.")],
    ]);
    client.failures[0] = const LlmException("bad key", statusCode: 401);
    final room = chatRoom(chatId);
    await room.loaded;
    await room.send("hi");
    await room.turnDone;
    expect(room.state.chat!.unfinished, isTrue);

    final woke = client.started.firstWhere((at) => at == 1);
    repo
        .inboxOf(chat)
        .post(
          const SubAgentReport(
            agentId: "w1",
            agent: "general",
            callId: "w1",
            output: "bg done",
          ),
        );
    await woke;
    await room.turnDone;

    expect(room.state.chat!.messages.last.plainText, "Heard it.");
  });

  test("a chat interrupted with the app still running, waiting on a "
      "sub-agent, leaves the call open, and Continue carries it on", () async {
    await wire([
      [taskCall("general", "count files", id: "t1")],
      [saidOnly("never heard")],
      [saidOnly("three")],
      [saidOnly("There are three.")],
    ]);
    final hold = client.holds[1] = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });
    final room = chatRoom(chatId);
    await room.loaded;
    // Mid-call: its model asked, the answer held.
    final asking = client.started.firstWhere((at) => at == 1);
    unawaited(room.send("how many files?"));
    await asking;

    // Unheard as the turn is cut off: a stopped one wakes nobody.
    const unheard = SubAgentReport(
      agentId: "w1",
      agent: "general",
      callId: "w1",
      output: "",
      stopped: true,
    );
    // And one that would wake it, which waits for the turn carried on.
    const waking = SubAgentReport(
      agentId: "w2",
      agent: "general",
      callId: "w2",
      output: "done",
    );
    repo.inboxOf(chat)
      ..post(unheard)
      ..post(waking);

    await room.interrupt();
    hold.complete();
    await room.turnDone;
    await TrackedDisk.atRest();
    expect(
      room.state.chat!.messages.last.parts.whereType<ToolResultPart>(),
      isEmpty,
    );
    expect(repo.inboxOf(chat).unheard, [unheard, waking]);
    expect(room.state.chat!.unfinished, isTrue);
    expect(client.calls, hasLength(2));

    await room.resume();
    await room.turnDone;

    final answered = room.state.chat!.messages
        .expand((m) => m.parts.whereType<ToolResultPart>())
        .single
        .result;
    expect(answered.output, contains("three"));
    // What was reported meanwhile rides it, so nothing is left to wake for.
    expect(answered.notes, [unheard.note, waking.note]);
    expect(repo.inboxOf(chat).unheard, isEmpty);
    expect(client.calls, hasLength(4));
  });

  test("a sub-agent that finished as its parent was cut off answers the "
      "call carried on, rather than reading as cut off", () async {
    await wire([
      [saidOnly("three")],
    ]);
    await delegation().start(id: "t1", agent: "general", prompt: "count");
    await rooms.leave(() async {});
    rooms = SubAgentRooms(repo, openChat: opened.add);
    final history = [
      said("u1", MessageRole.user, "how many?"),
      Message(
        id: "a1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026),
        parts: [
          const MessagePart.toolCall(
            toolCall: ToolCall(
              id: "t1",
              name: "task",
              argumentsJson: '{"agent":"general","prompt":"count"}',
            ),
          ),
        ],
      ),
    ];

    final result = await delegation(
      conversation: history,
    ).resume("t1", callId: "t1");

    expect(result?.returnCode, 0);
    expect(result?.output, contains("three"));
  });

  test("a fork carries the compaction that summarizes what it copies", () {
    final copied = [
      said("u1", MessageRole.user, "build it"),
      said("a1", MessageRole.assistant, "built"),
      said("u2", MessageRole.user, "now test it"),
    ];
    const summary = ConversationCompaction(
      upToMessageId: "a1",
      summary: "It was built.",
    );
    const elsewhere = ConversationCompaction(
      upToMessageId: "gone",
      summary: "Not copied.",
    );

    final records = forkRecords(copied, [summary, elsewhere]);

    expect(
      records.whereType<CompactionRecord>().single.summary,
      "It was built.",
    );
  });

  group("past what one turn holds", () {
    test("a sub-agent compacts between its turns, as a chat does", () async {
      // Past the default share of the smallest window a reply's own
      // system prompt fills.
      await wire([
        [saidOnly("done")],
        [saidOnly("It looked and was done.")],
      ], totalContext: AppSettings.minTotalContext);
      final compacted = repo.subAgentAppends.firstWhere(
        (a) => a.agentId == "s1" && a.records.any((r) => r is CompactionRecord),
      );

      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await compacted;

      final records = await repo.subAgentRecords(chatId, "s1");
      expect(
        records.whereType<CompactionRecord>().single.summary,
        contains("It looked and was done."),
      );
    });

    test("a turn stopped while its sub-agent compacts never asks it, and "
        "does not wait for the compaction", () async {
      await wire([
        [saidOnly("done")],
        [saidOnly("It looked and was done.")],
        [saidOnly("never asked")],
      ], totalContext: AppSettings.minTotalContext);
      final hold = client.holds[1] = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      final compacting = client.started.firstWhere((at) => at == 1);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await compacting;
      final d = delegation();
      final waited = d.message("s1", "and then?", callId: "m1");
      await TrackedDisk.atRest();

      await d.cancel();
      await waited;
      final calledWhileCompacting = client.calls.length;
      hold.complete();
      await TrackedDisk.atRest();

      expect(calledWhileCompacting, 2);
      expect(client.calls, hasLength(2));
    });

    test("a message queued behind another's turn waits for the compaction "
        "that turn leaves running", () async {
      await wire([
        [saidOnly("done")],
        [saidOnly("It looked and was done.")],
        [saidOnly("a answer")],
        [saidOnly("It said a.")],
        [saidOnly("b answer")],
        [saidOnly("It said b.")],
      ], totalContext: AppSettings.minTotalContext);
      final first = client.holds[1] = Completer<void>();
      addTearDown(() {
        if (!first.isCompleted) first.complete();
      });
      final compacting = client.started.firstWhere((at) => at == 1);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await compacting;
      await delegation().message("s1", "a", callId: "b1", background: true);
      final waited = delegation().message("s1", "b", callId: "m1");
      first.complete();

      expect((await waited).output, contains("b answer"));
      // A compaction is offered no tools.
      expect(
        [for (final call in client.calls.take(5)) call.tools.isEmpty],
        [false, true, false, true, false],
      );
    });

    test("a turn stopped while its call waits behind a background one's turn "
        "returns at once, and leaves that turn alone", () async {
      await wire([
        [saidOnly("done")],
        [saidOnly("It looked and was done.")],
        [saidOnly("bg answer")],
        [saidOnly("never asked")],
      ], totalContext: AppSettings.minTotalContext);
      final compaction = client.holds[1] = Completer<void>();
      final background = client.holds[2] = Completer<void>();
      addTearDown(() {
        for (final hold in [compaction, background]) {
          if (!hold.isCompleted) hold.complete();
        }
      });
      final compacting = client.started.firstWhere((at) => at == 1);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      await compacting;
      // The background call first, so the one waited on is behind it.
      await delegation().message("s1", "a", callId: "b1", background: true);
      final d = delegation();
      final waited = d.message("s1", "b", callId: "m1");
      final working = client.started.firstWhere((at) => at == 2);
      compaction.complete();
      await working;

      await d.cancel();
      await waited;

      final reported = repo.inboxOf(chat).posted.first;
      background.complete();
      final report = await reported as SubAgentReport;
      expect(report.callId, "b1");
      expect(report.output, contains("bg answer"));
      await TrackedDisk.atRest();
      final said = [for (final m in await transcript("s1")) m.plainText];
      expect(said, contains("a"));
      expect(said, isNot(contains("b")));
    });

    test("a message waited on, to one whose background call waits for a "
        "place, is answered in a turn of its own", () async {
      // The waited-on turn takes a step after the place frees: one said to
      // it by then would be read there.
      await wire([
        [saidOnly("s0 done")],
        [bashCall("ls", id: "c1")],
        [saidOnly("fg answer")],
        [saidOnly("bg answer")],
      ], maxInBackground: 1);
      final first = client.holds[0] = Completer<void>();
      final second = client.holds[1] = Completer<void>();
      addTearDown(() {
        for (final hold in [first, second]) {
          if (!hold.isCompleted) hold.complete();
        }
      });
      final d = delegation();
      final s0Asking = client.started.firstWhere((at) => at == 0);
      await d.start(id: "s0", agent: "general", prompt: "a", background: true);
      await s0Asking;
      await d.start(id: "s1", agent: "general", prompt: "b", background: true);
      final fgAsking = client.started.firstWhere((at) => at == 1);
      final waited = d.message("s1", "c", callId: "m1");
      await fgAsking;

      // A place frees while the message's turn runs.
      final reports = repo
          .inboxOf(chat)
          .posted
          .where((r) => r is SubAgentReport)
          .cast<SubAgentReport>()
          .take(2)
          .toList();
      first.complete();
      await TrackedDisk.atRest();
      second.complete();

      final answered = (await waited).output;
      expect(answered, contains("fg answer"));
      expect(answered, isNot(contains("bg answer")));
      final s1 = (await reports).singleWhere((r) => r.agentId == "s1");
      expect(s1.output, contains("bg answer"));
      expect(s1.output, isNot(contains("fg answer")));
    });

    test("background ones past the cap wait for a place", () async {
      await wire([
        [saidOnly("first")],
        [saidOnly("second")],
      ], maxInBackground: 1);
      final hold = client.holds[0] = Completer<void>();
      final first = client.started.firstWhere((at) => at == 0);
      final d = delegation();
      await d.start(id: "s1", agent: "general", prompt: "a", background: true);
      await first;

      await d.start(id: "s2", agent: "general", prompt: "b", background: true);
      final listed = [for (final r in rooms.of(chatId).running.value) r.id];
      final calledMeanwhile = client.calls.length;
      final second = client.started.firstWhere((at) => at == 1);
      hold.complete();
      await second;

      expect(listed, ["s1", "s2"], reason: "a waiting one is listed");
      expect(calledMeanwhile, 1);
    });

    /// A chat's history: the user asked, and the agent started [ids] in the
    /// background, each call answered at once.
    List<Message> startedInTheBackground(List<String> ids) => [
      said("u1", MessageRole.user, "test it"),
      Message(
        id: "a1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026),
        parts: [
          for (final id in ids) ...[
            MessagePart.toolCall(
              toolCall: ToolCall(
                id: id,
                name: "task",
                argumentsJson:
                    '{"agent":"general","prompt":"run $id",'
                    '"background":true}',
              ),
            ),
            MessagePart.toolResult(
              result: ToolResult(
                callId: id,
                returnCode: 0,
                output: startedInBackground(id, "general"),
                backgrounded: true,
              ),
            ),
          ],
        ],
      ),
    ];

    test("one stopped while it waits for a place never runs, and reports "
        "that it was stopped", () async {
      await wire([
        [saidOnly("first")],
        [saidOnly("never asked")],
      ], maxInBackground: 1);
      final hold = client.holds[0] = Completer<void>();
      final first = client.started.firstWhere((at) => at == 0);
      final d = delegation();
      await d.start(id: "s1", agent: "general", prompt: "a", background: true);
      await first;
      await d.start(
        id: "s2",
        agent: "general",
        prompt: "draw the plan",
        background: true,
      );
      final reports = repo
          .inboxOf(chat)
          .posted
          .where((r) => r is SubAgentReport)
          .cast<SubAgentReport>();
      final droppedFirst = reports.first;

      final stopped = await d.stop("s2");
      // Its report is posted once its transcript is written, after the stop
      // returns; s1, still held, cannot report before it.
      final dropped = await droppedFirst;
      final doneNext = reports.first;
      hold.complete();
      final done = await doneNext;

      expect(stopped.output, "Stopped sub-agent s2.");
      expect((dropped.agentId, dropped.stopped), ("s2", true));
      expect(dropped.notification, isNull);
      expect((done.agentId, done.output), ("s1", "first"));
      expect(client.calls, hasLength(1));

      // Nor after a restart: its transcript says it was stopped, and with no
      // places anything asked again would wait, listed.
      await rooms.leave(() async {});
      rooms = SubAgentRooms(repo, openChat: opened.add, maxInBackground: 0);
      await rooms
          .of(chatId)
          .carryOnBackground(startedInTheBackground(["s1", "s2"]));

      expect(rooms.of(chatId).running.value, isEmpty);

      // Asked again, the model never reads what was stopped.
      await delegation(
        conversation: startedInTheBackground(["s1", "s2"]),
      ).message("s2", "later", callId: "m2");
      expect(
        shown(client.sent.length - 1),
        isNot(contains(contains("draw the plan"))),
      );
    });

    test("one asked twice while it waits, given a second place mid-turn, "
        "answers each in its own turn", () async {
      await wire([
        [saidOnly("a done")],
        [saidOnly("x done")],
        // A step to steer into, were the second asked mid-turn.
        [bashCall("ls")],
        [saidOnly("b done")],
        [saidOnly("more done")],
      ], maxInBackground: 2);
      final holdA = client.holds[0] = Completer<void>();
      final holdX = client.holds[1] = Completer<void>();
      final holdB = client.holds[2] = Completer<void>();
      addTearDown(() {
        for (final hold in [holdA, holdX, holdB]) {
          if (!hold.isCompleted) hold.complete();
        }
      });
      final both = client.started.take(2).toList();
      final b = client.started.firstWhere((at) => at == 2);
      final d = delegation();
      final reports = repo.inboxOf(chat).posted.take(4).toList();
      final xDone = repo
          .inboxOf(chat)
          .posted
          .firstWhere((r) => (r as SubAgentReport).callId == "x");
      await d.start(id: "s1", agent: "general", prompt: "a", background: true);
      await d.start(id: "x", agent: "general", prompt: "x", background: true);
      await both;
      await d.start(id: "s2", agent: "general", prompt: "b", background: true);
      await d.message("s2", "more", callId: "m1", background: true);

      holdA.complete();
      await b;
      holdX.complete();
      // Its place given to the second ask while the first is mid-step.
      await xDone;
      await TrackedDisk.atRest();
      holdB.complete();
      final told = (await reports).cast<SubAgentReport>();

      final outputs = {for (final r in told) r.callId: r.output};
      // s1 and x start together, so which reply each takes is not fixed.
      expect({outputs["s1"], outputs["x"]}, {"a done", "x done"});
      expect((outputs["s2"], outputs["m1"]), ("b done", "more done"));
    });

    test("one asked again while it waits for a place answers both, in "
        "turn", () async {
      await wire([
        [saidOnly("first")],
        [saidOnly("b done")],
        [saidOnly("more done")],
      ], maxInBackground: 1);
      final hold = client.holds[0] = Completer<void>();
      final first = client.started.firstWhere((at) => at == 0);
      final d = delegation();
      await d.start(id: "s1", agent: "general", prompt: "a", background: true);
      await first;
      await d.start(id: "s2", agent: "general", prompt: "b", background: true);
      await d.message("s2", "more", callId: "m1", background: true);
      final reports = repo.inboxOf(chat).posted.take(3).toList();

      hold.complete();
      final told = (await reports).cast<SubAgentReport>();

      expect(
        {for (final r in told) r.callId: r.output},
        {"s1": "first", "s2": "b done", "m1": "more done"},
      );
      expect(
        (await transcript(
          "s2",
        )).where((m) => m.role == MessageRole.user).map((m) => m.plainText),
        ["b", "more"],
      );
    });

    test("a message still owed an answer when the app went is carried on "
        "once, as the call's result rather than a report", () async {
      await wire([
        [saidOnly("done")],
        [saidOnly("never heard")],
        [saidOnly("more done")],
      ]);
      final d = delegation();
      final firstReport = repo.inboxOf(chat).posted.first;
      await d.start(id: "s1", agent: "general", prompt: "go", background: true);
      await firstReport;
      final hold = client.holds[1] = Completer<void>();
      addTearDown(hold.complete);
      final asking = client.started.firstWhere((at) => at == 1);
      unawaited(d.message("s1", "more", callId: "m1"));
      await asking;
      await rooms.leave(() async {});
      rooms = SubAgentRooms(repo, openChat: opened.add);
      ToolCall call(String id, String name, String args) =>
          ToolCall(id: id, name: name, argumentsJson: args);
      final history = [
        said("u1", MessageRole.user, "test it"),
        Message(
          id: "a1",
          role: MessageRole.assistant,
          createdAt: DateTime.utc(2026),
          parts: [
            MessagePart.toolCall(
              toolCall: call(
                "s1",
                "task",
                '{"agent":"general","prompt":"go","background":true}',
              ),
            ),
            MessagePart.toolResult(
              result: ToolResult(
                callId: "s1",
                returnCode: 0,
                output: startedInBackground("s1", "general"),
                backgrounded: true,
              ),
            ),
            MessagePart.toolCall(
              toolCall: call(
                "m1",
                "send_message",
                '{"to":"s1","message":"more"}',
              ),
            ),
          ],
        ),
      ];

      final result = await delegation(
        conversation: history,
      ).resume("s1", callId: "m1");

      // Whatever else the reopening set going has posted by now.
      await TrackedDisk.atRest();

      expect(result?.output, contains("more done"));
      expect(client.calls, hasLength(3));
      expect(
        repo
            .inboxOf(chat)
            .unheard
            .whereType<SubAgentReport>()
            .map((r) => r.callId),
        ["s1"],
      );
    });

    test("one still waiting for a place when the app went is asked again "
        "as its chat opens, and reports", () async {
      await wire([
        [saidOnly("never heard")],
        [saidOnly("s1 green")],
        [saidOnly("s2 green")],
      ], maxInBackground: 1);
      // Held for good: the launch that started it is gone.
      final hold = client.holds[0] = Completer<void>();
      addTearDown(hold.complete);
      final asking = client.started.firstWhere((at) => at == 0);
      for (final id in ["s1", "s2"]) {
        await delegation().start(
          id: id,
          agent: "general",
          prompt: "run $id",
          background: true,
        );
      }
      await asking;
      await rooms.leave(() async {});
      rooms = SubAgentRooms(repo, openChat: opened.add);
      final reported = repo.inboxOf(chat).posted.take(2).toList();

      await repo.append(
        chatId,
        recordsOf(startedInTheBackground(["s1", "s2"])),
      );
      chatRoom(chatId);

      final reports = (await reported).cast<SubAgentReport>();
      expect(
        {for (final r in reports) r.agentId: r.output},
        {"s1": contains("green"), "s2": contains("green")},
      );
      // As the agent its call named.
      expect(reports.singleWhere((r) => r.agentId == "s2").agent, "general");
      expect((await transcript("s2")).first.plainText, "run s2");
    });

    test("one cut off and stopped while it waits to be carried on is closed "
        "as stopped, and no later launch carries it on", () async {
      await wire([
        [saidOnly("never heard")],
        [saidOnly("carried on")],
      ]);
      // Held for good: the launch that started it is gone.
      final hold = client.holds[0] = Completer<void>();
      addTearDown(hold.complete);
      final asking = client.started.firstWhere((at) => at == 0);
      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "run s1",
        background: true,
      );
      await asking;
      await rooms.leave(() async {});
      final history = startedInTheBackground(["s1"]);

      // No places: it waits to be carried on, and is stopped there.
      rooms = SubAgentRooms(repo, openChat: opened.add, maxInBackground: 0);
      await rooms.of(chatId).carryOnBackground(history);
      expect(rooms.of(chatId).running.value.map((r) => r.id), ["s1"]);
      final stopped = repo.inboxOf(chat).posted.first;
      await rooms.of(chatId).stop("s1");
      expect((await stopped as SubAgentReport).stopped, isTrue);
      await rooms.leave(() async {});

      rooms = SubAgentRooms(repo, openChat: opened.add);
      await rooms.of(chatId).carryOnBackground(history);
      await TrackedDisk.atRest();

      expect(rooms.of(chatId).running.value, isEmpty);
      expect(client.calls, hasLength(1));
    });

    test("what a chat had unheard when the app went is kept for the next "
        "launch, until it is heard", () async {
      await wire([]);
      final store = FileChatStore(config);
      const report = SubAgentReport(
        agentId: "s1",
        agent: "general",
        callId: "s1",
        output: "three files",
      );
      final first = ChatInboxes(store);
      first.forChat(chatId).post(report);
      first.of(chat.child("s1")).post(report);
      await first.close();

      final next = ChatInboxes(store);
      await next.restore(chatId);
      final [kept] = next.forChat(chatId).unheard;
      expect(
        (kept.key, kept.note, kept.notification),
        (report.key, report.note, report.notification),
      );
      expect(next.of(chat.child("s1")).unheard, hasLength(1));
      next.forChat(chatId).takeNotes();
      next.of(chat.child("s1")).takeNotes();
      await next.close();

      final last = ChatInboxes(store);
      await last.restore(chatId);
      expect(last.forChat(chatId).unheard, isEmpty);
    });

    test("a kept file that cannot be read is written over, and the chat "
        "still opens", () async {
      await wire([]);
      final store = FileChatStore(config);
      // Not UTF-8: the read itself throws.
      File(config.unheardFile(chatId)).writeAsBytesSync([0xff, 0xfe, 0xfd]);

      final inboxes = ChatInboxes(store);
      await inboxes.restore(chatId);
      expect(inboxes.forChat(chatId).unheard, isEmpty);

      inboxes
          .forChat(chatId)
          .post(
            const SubAgentReport(
              agentId: "s1",
              agent: "general",
              callId: "s1",
              output: "",
            ),
          );
      await inboxes.close();
      final next = ChatInboxes(store);
      await next.restore(chatId);
      expect(next.forChat(chatId).unheard, hasLength(1));
    });

    test("a chat a kept report would wake is one to open at launch; one "
        "that wakes nobody is not", () async {
      await wire([]);
      final store = FileChatStore(config);
      Future<void> keep(SubAgentReport report) async {
        final inboxes = ChatInboxes(store);
        inboxes.forChat(chatId).post(report);
        await inboxes.close();
      }

      await keep(
        const SubAgentReport(
          agentId: "s1",
          agent: "general",
          callId: "s1",
          output: "",
          stopped: true,
        ),
      );
      expect(await repo.chatsOwedAWake(), isEmpty);

      await keep(
        const SubAgentReport(
          agentId: "s2",
          agent: "general",
          callId: "s2",
          output: "done",
        ),
      );
      expect(await repo.chatsOwedAWake(), [chatId]);
    });

    test(
      "a turn stopped while its sub-agent's room opens never asks it",
      () async {
        await wire([
          [saidOnly("never asked")],
        ]);
        final d = delegation();
        final result = d.start(id: "s1", agent: "general", prompt: "go");

        await d.cancel();

        expect((await result).exceptionInfo, contains("was not asked"));
        expect(client.calls, isEmpty);
      },
    );

    test("a turn stopped while it starts a background sub-agent never "
        "starts it", () async {
      await wire([
        [saidOnly("never asked")],
      ]);
      final d = delegation();
      final result = d.start(
        id: "s1",
        agent: "general",
        prompt: "go",
        background: true,
      );

      await d.cancel();

      expect((await result).exceptionInfo, contains("was not asked"));
      await TrackedDisk.atRest();
      expect(client.calls, isEmpty);
    });

    test("a turn stopped as its sub-agent's turn starts stops that turn "
        "before the model is asked", () async {
      await wire([
        [saidOnly("never asked")],
      ]);
      final d = delegation();
      final listed = working("s1");
      final result = d.start(id: "s1", agent: "general", prompt: "go");
      await listed;

      await d.cancel();
      await result;
      await TrackedDisk.atRest();

      expect(client.calls, isEmpty);
    });

    test("a chat deleted is let go of", () async {
      await wire([]);
      final children = rooms.of(chatId);

      rooms.hear(Deleted(chatId));

      expect(rooms.of(chatId), isNot(same(children)));
    });

    test("one from before a restart is idle to `stop`, and the ids an unknown "
        "one is told of name the chat's sub-sessions too", () async {
      await wire([
        [saidOnly("done")],
        [saidOnly("started")],
      ]);
      await delegation().start(id: "s1", agent: "general", prompt: "look");
      final session = await delegation().startSession(
        title: "docs",
        prompt: "go",
      );
      await rooms.leave(() async {});
      rooms = SubAgentRooms(repo, openChat: opened.add);
      final history = startedInTheBackground(["s1"]);

      final idle = await delegation(conversation: history).stop("s1");
      final unknown = await delegation(conversation: history).stop("nobody");

      expect(idle.output, "Sub-agent s1 is idle.");
      expect(unknown.exceptionInfo, contains("s1, ${session.id}"));
    });

    test("one left working when the app went is carried on as its chat "
        "opens, and reports", () async {
      await wire([
        [saidOnly("never heard")],
        [saidOnly("all green")],
      ]);
      // Held for good: the launch that started it is gone.
      final hold = client.holds[0] = Completer<void>();
      addTearDown(hold.complete);
      final asking = client.started.firstWhere((at) => at == 0);
      await delegation().start(
        id: "s1",
        agent: "general",
        prompt: "run the tests",
        background: true,
      );
      await asking;
      await rooms.leave(() async {});
      // A new launch's registry, over the same chat.
      rooms = SubAgentRooms(repo, openChat: opened.add);
      final reported = repo.inboxOf(chat).posted.first;
      final history = [
        said("u1", MessageRole.user, "test it"),
        Message(
          id: "a1",
          role: MessageRole.assistant,
          createdAt: DateTime.utc(2026),
          parts: [
            const MessagePart.toolCall(
              toolCall: ToolCall(
                id: "s1",
                name: "task",
                argumentsJson:
                    '{"agent":"general","prompt":"run the tests",'
                    '"background":true}',
              ),
            ),
            MessagePart.toolResult(
              result: ToolResult(
                callId: "s1",
                returnCode: 0,
                output: startedInBackground("s1", "general"),
                backgrounded: true,
              ),
            ),
          ],
        ),
      ];

      await repo.append(chatId, recordsOf(history));
      chatRoom(chatId);
      final report = await reported as SubAgentReport;

      expect(report.agentId, "s1");
      expect(report.output, contains("all green"));
      expect(report.failed, isFalse);
    });
  });

  group("a call that can be moved to the background", () {
    Delegation raw({String participant = "athena", bool omada = false}) =>
        backend.delegation!(
          chat,
          project: null,
          conversation: const [],
          compactions: const [],
          parentChat: null,
          participant: participant,
          omada: omada,
        );

    test(
      "an Omada member's call is theirs to stop, and not another's",
      () async {
        await wire([
          [saidOnly("one")],
        ]);
        final hold = client.holds[0] = Completer<void>();
        final action = await raw(
          participant: "general",
          omada: true,
        ).start(id: "s1", agent: "general", prompt: "look");
        await working("s1");

        expect(action.canStop, isTrue);
        expect(action.canBackground, isFalse);
        expect(rooms.of(chatId).actionOf("s1")?.canStop, isTrue);

        final theirs = await raw(omada: true).stop("s1");
        expect(theirs.returnCode, -1);
        expect(theirs.exceptionInfo, contains("No sub-agent is called s1"));

        await action.stop();
        hold.complete();
        await action.result;
      },
    );

    test(
      "a foreground call moved midway answers at once, and reports once",
      () async {
        await wire([
          [saidOnly("s1 done")],
        ]);
        final hold = client.holds[0] = Completer<void>();
        final action = await raw().start(
          id: "s1",
          agent: "general",
          prompt: "run",
        );
        await working("s1");
        expect(action.canBackground, isTrue);
        expect(action.canStop, isTrue);
        final reported = repo
            .inboxOf(chat)
            .posted
            .where((r) => r is SubAgentReport)
            .cast<SubAgentReport>()
            .first;

        expect(await action.background(), isTrue);
        final answer = await action.result;
        expect(answer.backgrounded, isTrue);
        expect(answer.output, startedInBackground("s1", "general"));
        expect(action.canBackground, isFalse);
        expect(rooms.of(chatId).running.value.single.background, isTrue);

        hold.complete();
        final report = await reported;
        expect(report.callId, "s1");
        expect(report.output, contains("s1 done"));
        await TrackedDisk.atRest();
        expect(
          repo
              .inboxOf(chat)
              .unheard
              .whereType<SubAgentReport>()
              .map((r) => r.callId),
          ["s1"],
        );
      },
    );

    test(
      "stopping a foreground call answers it without stopping the turn",
      () async {
        await wire([
          [saidOnly("halfway")],
          [saidOnly("s1 done")],
        ]);
        final hold = client.holds[0] = Completer<void>();
        final action = await raw().start(
          id: "s1",
          agent: "general",
          prompt: "run",
        );
        await working("s1");

        await action.stop();
        hold.complete();
        final answer = await action.result;
        expect(answer.returnCode, -1);
        expect(answer.exceptionInfo, contains("stopped"));
      },
    );
  });
}

/// A turn's delegation as the tests ask it: each call answers with what the
/// call waits on, as a foreground `task` or `send_message` does.
class _Answered {
  _Answered(this._inner);

  final Delegation _inner;

  bool get startsSessions => _inner.startsSessions;

  bool get hasParent => _inner.hasParent;

  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) async => (await _inner.start(
    id: id,
    agent: agent,
    prompt: prompt,
    fork: fork,
    background: background,
  )).result;

  Future<ShellResult> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) async => (await _inner.message(
    to,
    text,
    callId: callId,
    background: background,
  )).result;

  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  }) => _inner.startSession(title: title, prompt: prompt, fork: fork);

  Future<ShellResult> stop(String id) => _inner.stop(id);

  Future<ShellResult?> resume(String id, {required String callId}) =>
      _inner.resume(id, callId: callId);

  Future<void> cancel() => _inner.cancel();
}
