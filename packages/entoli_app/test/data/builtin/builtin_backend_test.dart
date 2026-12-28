import "dart:async";
import "dart:io";
import "dart:convert";

import "package:file/local.dart";
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/projection.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_app/data/builtin/llm/providers/claude_cli.dart";
import "package:entoli_app/data/builtin/llm/providers/codex_cli.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/agent/memory/instructions.dart"
    show InstructionFile, renderInstructions;
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/agent/tools/participants_tool.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart"
    show appleModelId, appleProviderId;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/templates.dart" show entoliCreditTrailer;

import "../../fakes.dart";
import "../../harness.dart";
import "../../tracked_disk.dart";
import "builtin_fakes.dart";

void main() {
  const chatId = "chat-1";
  final sentAt = DateTime(2026);
  late AppConfig config;
  late FakeLlmClient client;
  late FakeShell shell;
  late List<LlmProviderConfig> providers;

  final finish = saidOnly("done");
  ShellResult okEmpty(String command) => ok("");

  setUp(() {
    config = tempConfig("agent_chat_builtin_");
    providers = const [
      LlmProviderConfig(
        id: "fake",
        api: LlmApi.openai,
        baseUrl: "https://example.test/v1",
        defaultModelId: "fake-model",
      ),
    ];
  });

  BuiltinBackend backendOver(
    List<List<LlmChunk>> turns, {
    ShellResult Function(String)? respond,
    PromptLibrary? library,
    BuiltinOptions options = const BuiltinOptions(),
    LlmClient? judge,
    List<LlmProvider> endpoints = const [],
    AgentBrowser? browser,
  }) {
    // Its own: work a test leaves running would take the next test's reply.
    final model = client = FakeLlmClient(turns);
    shell = FakeShell(respond ?? okEmpty);
    final backend = BuiltinBackend(
      config: config,
      settings: SettingsRepo(AppData(config)),
      shell: shell,
      webSearch: FakeWebSearch(),
      store: FileChatStore(config),
      options: options,
      browser: browser ?? const UnavailableAgentBrowser(),
      delegation:
          (
            _, {
            required project,
            required conversation,
            required compactions,
            required parentChat,
            required participant,
            required omada,
          }) => UnusedDelegation(),
      registry: LlmRegistry(
        endpoints: () => [
          for (final p in providers) FakeProvider(p, (_, _) => model),
          if (judge != null)
            FakeProvider(
              const LlmProviderConfig(
                id: "judge",
                api: LlmApi.openai,
                baseUrl: "https://judge.test/v1",
                defaultModelId: "judge-model",
              ),
              (_, _) => judge,
            ),
          ...endpoints,
        ],
        lookupEnv: (_) => null,
        lookupKey: (_) => null,
      ),
    );
    // Athena, the default route, is in every library; a test with no library
    // of its own gets the default project's bundled agents.
    backend.setLibrary(
      null,
      PromptLibrary([
        for (final name in [
          "athena",
          if (library == null) ...["explore", "general"],
        ])
          PromptDocument.parse(CompletionKind.agent, name, "You help."),
        for (final kind in CompletionKind.values) ...?library?.entries(kind),
      ]),
    );
    return backend;
  }

  /// Defaults to the chat setting that does not stop to ask, and dates the
  /// message at [sentAt], since what the model is shown of a user turn carries
  /// the date it was sent — so a test comparing a live session against one
  /// rebuilt from a log has to date both the same. [references] are the
  /// turn's `/skill` and `@agent` names.
  Future<List<AgentEvent>> send(
    BuiltinBackend backend,
    String text, {
    String? model = "fake-model",
    String? provider = "fake",
    String? project,
    bool sharedWorkspace = true,
    Set<AgentCapability> disabled = const {},
    List<Message> history = const [],
    List<MessagePart> files = const [],
    List<String> references = const [],
    DateTime? at,
    MemorySettings memory = MemorySettings.off,
    String? bundledInstructions,
    bool includesUserInstructions = false,
    ApproveMode approveMode = ApproveMode.never,
    List<PermissionRule> permissions = const [],
    String participant = "athena",
    bool omada = false,
    bool madeUsingEntoli = AppSettings.defaultMadeUsingEntoli,
    List<ConversationCompaction> compactions = const [],
  }) => backend
      .sendPrompt(
        ConversationRef.chat(chatId),
        participant: participant,
        compactions: compactions,
        // Addressed the way the room stamps every say: to who answers it.
        userMessage(
          text,
          at: at ?? sentAt,
          references: references,
          files: files,
        ).copyWith(addressees: ["@$participant"]),
        history: history,
        settings: TurnSettings(
          model: model,
          provider: provider,
          project: project,
          approveMode: approveMode,
          policy: () async => StandingPermissions(permissions: permissions),
          memory: memory,
          sharedWorkspace: sharedWorkspace,
          disabled: disabled,
          bundledInstructions: bundledInstructions,
          includesUserInstructions: includesUserInstructions,
          omada: omada,
          madeUsingEntoli: madeUsingEntoli,
        ),
      )
      .toList();

  /// Carrying on the turn [history] ends in, under the same settings [send]
  /// uses.
  Future<List<AgentEvent>> resuming(
    BuiltinBackend backend,
    List<Message> history,
  ) => backend
      .resumeTurn(
        ConversationRef.chat(chatId),
        participant: "athena",
        history: history,
        settings: const TurnSettings(
          model: "fake-model",
          provider: "fake",
          approveMode: ApproveMode.never,
        ),
      )
      .toList();

  /// A turn left running for the test to answer, on a command to approve or a
  /// question to pick from.
  Stream<AgentEvent> asking(
    BuiltinBackend backend,
    String text, {
    ApproveMode approveMode = ApproveMode.ask,
  }) => backend.sendPrompt(
    ConversationRef.chat(chatId),
    participant: "athena",
    userMessage(text, at: sentAt),
    settings: TurnSettings(
      model: "fake-model",
      provider: "fake",
      approveMode: approveMode,
    ),
  );

  group("picking where the turn runs", () {
    test("a chat with no provider is told to configure one", () async {
      final backend = backendOver([]);
      final events = await send(backend, "hi", provider: null, model: null);

      expect(
        events.whereType<ErrorEvent>().single.message,
        contains("No model is selected"),
      );
      expect(events.last, isA<DoneEvent>());
    });

    // Its window is mostly the agent's prompt and tools, so it answers the
    // title's ask and nothing else.
    test("the Apple system model answers a title and no turn", () async {
      providers = const [
        LlmProviderConfig(
          id: appleProviderId,
          api: LlmApi.openai,
          baseUrl: "",
          defaultModelId: appleModelId,
        ),
      ];
      final backend = backendOver([
        [saidOnly("Sorting records")],
      ]);

      for (final model in [appleModelId, null]) {
        final events = await send(
          backend,
          "hi",
          provider: appleProviderId,
          model: model,
        );
        expect(
          events.whereType<ErrorEvent>().single.message,
          contains("only names chats"),
        );
      }
      expect(client.sent, isEmpty);

      expect(
        await backend.ask(
          "name this",
          model: appleModelId,
          provider: appleProviderId,
        ),
        "Sorting records",
      );
    });

    test(
      "an Omada-on turn offers the task tool and runs the room note",
      () async {
        final backend = backendOver([
          [finish],
        ]);

        await send(
          backend,
          "hi",
          omada: true,
          bundledInstructions: myTeamNote,
          includesUserInstructions: true,
        );

        final tools = client.calls.single.tools.map((t) => t.name).toSet();
        expect(tools, contains("task"));
        expect(tools, contains("stop"));
        expect(tools, isNot(contains("send_message")));
        expect(tools, isNot(contains("start_session")));
        final task = client.calls.single.tools.firstWhere(
          (t) => t.name == "task",
        );
        expect(
          (task.schema["properties"] as Map).containsKey("background"),
          isFalse,
        );
        expect(task.description, isNot(contains("send_message")));
        final stop = client.calls.single.tools.firstWhere(
          (t) => t.name == "stop",
        );
        expect(stop.description, contains("sub-agent"));
        expect(stop.description, isNot(contains("send_message")));
        final turnMessage = client.sent.first[1].text;
        expect(turnMessage, contains(myTeamNote!));
      },
    );

    test("an omada turn offers the roster from the project's library, and a "
        "direct one offers nothing", () async {
      final library = PromptLibrary([
        PromptDocument.parse(
          CompletionKind.agent,
          "explore",
          "---\ndescription: Fast explorer\n---\nYou explore.",
        ),
      ]);
      final room = backendOver([
        [fileCall(listParticipantsToolName, {})],
        [finish],
      ], library: library);
      final events = await send(room, "hi", omada: true, project: "Team");

      expect(
        client.calls.first.tools.map((t) => t.name),
        contains(listParticipantsToolName),
      );
      // The roster is the project's agent library, resolved where the turn
      // is composed to run.
      expect(
        events.whereType<ToolResultEvent>().single.result.output,
        contains("@explore — Fast explorer"),
      );
      expect(
        events.whereType<ToolResultEvent>().single.result.output,
        isNot(contains("@general")),
      );

      final direct = backendOver([
        [finish],
      ], library: library);
      await send(direct, "hi");
      expect(
        client.calls.first.tools.map((t) => t.name),
        isNot(contains(listParticipantsToolName)),
      );
    });

    test("a turn for an agent the library no longer holds fails, and says "
        "why", () async {
      final backend = backendOver([
        [finish],
      ]);
      final events = await send(backend, "carry on", participant: "ghost");

      expect(
        events.whereType<ErrorEvent>().single.message,
        contains("@ghost no longer exists"),
      );
      expect(client.calls, isEmpty);
    });

    test("a participant's turn is told its own handle", () async {
      final library = PromptLibrary([
        PromptDocument.parse(
          CompletionKind.agent,
          "explore",
          "---\ndescription: Fast explorer\n---\nYou explore.",
        ),
      ]);
      final room = backendOver([
        [finish],
      ], library: library);
      await send(
        room,
        "hi",
        omada: true,
        project: "Team",
        participant: "explore",
      );

      expect(
        client.sent.first[1].text,
        contains("You are @explore.\n\nYou explore."),
      );
    });

    test("a participant's turn is offered its own tools, and another's "
        "is not narrowed by them", () async {
      final library = PromptLibrary([
        PromptDocument.parse(
          CompletionKind.agent,
          "explore",
          "---\ntools: read, bash(readonly)\n---\nYou explore.",
        ),
      ]);
      final room = backendOver([
        [finish],
        [finish],
      ], library: library);
      await send(
        room,
        "hi",
        omada: true,
        project: "Team",
        participant: "explore",
      );
      await send(room, "hi @explore", references: const ["@explore"]);

      Set<String> offered(int call) => {
        for (final tool in client.calls[call].tools) tool.name,
      };
      expect(offered(0), containsAll(["read", "bash"]));
      expect(offered(0), isNot(contains("write")));
      // An agent with a tools list starts no sub-agent that would run past it.
      expect(offered(0), isNot(contains("task")));
      expect(offered(1), containsAll(["read", "write", "bash"]));
      expect(
        client.calls[1].tools.firstWhere((t) => t.name == "bash").description,
        isNot(contains("Read-only")),
      );
    });

    test("a turn outside Omada still offers the task tool", () async {
      final backend = backendOver([
        [finish],
      ]);

      await send(backend, "hi");

      final tools = client.calls.single.tools.map((t) => t.name).toSet();
      expect(tools, contains("task"));
      // No note was handed, so nothing of the room reaches the prompt.
      expect(client.sent.first[1].text, isNot(contains(myTeamNote!)));
    });

    test("an Omada mention talks to the room, not to a sub-agent", () async {
      final backend = backendOver([
        [finish],
      ]);

      await send(
        backend,
        "hello @explore and @general",
        references: const ["@explore", "@general"],
        omada: true,
        project: "Team",
        participant: "explore",
      );

      final tools = client.calls.single.tools.map((t) => t.name).toSet();
      expect(tools, contains("task"));
      final turn = client.sent.first[1].text;
      expect(turn, isNot(contains("Agents the user named")));
      expect(turn, isNot(contains("hand it over with `task`")));
    });

    test(
      "a direct chat mention of an agent outside the room asks for a sub-agent",
      () async {
        final backend = backendOver([
          [finish],
        ]);

        await send(backend, "hello @explore", references: const ["@explore"]);

        final turn = client.sent.first[1].text;
        expect(turn, contains("Agents the user named"));
        expect(turn, contains("hand it over with `task`"));
      },
    );

    test("a provider that is not configured is named by its id", () async {
      final backend = backendOver([]);
      final events = await send(backend, "hi", provider: "ghost");

      expect(
        events.whereType<ErrorEvent>().single.message,
        "The fake-model provider (id: 'ghost') is not found. "
        "Please pick another model.",
      );
    });

    test("a provider's error names the provider and its id", () async {
      providers = const [
        LlmProviderConfig(
          id: "fake",
          name: "Fake API",
          api: LlmApi.openai,
          baseUrl: "https://example.test/v1",
          defaultModelId: "fake-model",
        ),
      ];
      final backend = backendOver([]);
      client.failures[0] = const LlmException("no", statusCode: 500);

      final events = await send(backend, "hi");

      expect(
        events.whereType<ErrorEvent>().single.message,
        "Fake API fake: HTTP 500: no",
      );
    });

    test("a refusal names the provider that refused", () async {
      final backend = backendOver([
        [saidOnly("", stop: LlmStop.refused)],
      ]);

      final events = await send(backend, "hi");

      expect(
        events.whereType<ErrorEvent>().single.message,
        "fake: The provider refused to answer this request.",
      );
    });

    test("a provider that names a default does not need it pinned", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi", model: null);

      expect(client.calls.single.model, "fake-model");
    });

    test("the turn's response length rides every request", () async {
      final backend = backendOver([
        [finish],
      ]);
      await backend
          .sendPrompt(
            ConversationRef.chat(chatId),
            participant: "athena",
            userMessage("hi", at: sentAt),
            settings: const TurnSettings(
              model: "fake-model",
              provider: "fake",
              approveMode: ApproveMode.never,
              responseLength: 2048,
              capResponseLength: true,
            ),
          )
          .toList();

      final limit = client.calls.single.outputLimit;
      expect((limit.length, limit.capped), (2048, true));
    });

    test(
      "a provider whose models are listed but default unnamed cannot be guessed at",
      () async {
        providers = const [
          LlmProviderConfig(
            id: "fake",
            api: LlmApi.openai,
            baseUrl: "https://example.test/v1",
          ),
        ];
        final backend = backendOver([]);
        final events = await send(backend, "hi", model: null);

        expect(events.whereType<ErrorEvent>(), hasLength(1));
      },
    );

    test("the turn runs in the chat's own workspace", () async {
      final backend = backendOver([
        [bashCall("pwd")],
        [finish],
      ]);
      await send(backend, "where am I?");

      expect(Directory(config.workspaceDir(chatId)).existsSync(), isTrue);
      expect(client.sent.first[1].text, contains(config.workspaceDir(chatId)));
    });

    test("a command is kept from the chat's attachments and every skills and "
        "agents directory there is", () async {
      Directory(config.bundledSkillsDir()).createSync(recursive: true);
      Directory(
        config.promptsDir(CompletionKind.skill),
      ).createSync(recursive: true);
      Directory(
        config.promptsDir(CompletionKind.agent),
      ).createSync(recursive: true);
      final backend = backendOver([
        [bashCall("ls")],
        [finish],
      ]);
      await send(backend, "look");

      expect(shell.readOnlys.single, [
        config.resourcesDir(chatId),
        config.bundledSkillsDir(),
        config.promptsDir(CompletionKind.skill),
        config.promptsDir(CompletionKind.agent),
      ]);
    });

    test("the model is told about the project workspace it shares", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi");

      expect(Directory(config.projectWorkspaceDir()).existsSync(), isTrue);
      expect(client.sent.first[1].text, contains(config.projectWorkspaceDir()));
    });

    test("workspace instructions are loaded and sent", () async {
      final backend = backendOver([
        [finish],
      ]);
      // The chat workspace is created by the turn; the project workspace is
      // where the AGENTS.md the loader should find lives.
      Directory(config.projectWorkspaceDir()).createSync(recursive: true);
      File(
        p.join(config.projectWorkspaceDir(), "AGENTS.md"),
      ).writeAsStringSync("project rules");

      await send(backend, "hi");

      expect(client.sent.first[1].text, contains("project rules"));
      expect(client.sent.first[1].text, contains("Workspace instructions"));
    });

    test(
      "a bundled note stands in for the files, and the files are not read",
      () async {
        final backend = backendOver([
          [finish],
        ]);
        Directory(config.projectWorkspaceDir()).createSync(recursive: true);
        File(
          p.join(config.projectWorkspaceDir(), "AGENTS.md"),
        ).writeAsStringSync("project rules");
        File(config.globalInstructionsFile).writeAsStringSync("global rules");

        await send(
          backend,
          "hi",
          project: "anonymous",
          sharedWorkspace: false,
          bundledInstructions: "This is an anonymous chat.",
          includesUserInstructions: false,
        );

        final system = client.sent.first[1].text;
        expect(system, contains("This is an anonymous chat."));
        expect(system, isNot(contains("project rules")));
        expect(system, isNot(contains("global rules")));
      },
    );

    test("a bundled note that includes the user's instructions reads the "
        "files after it, so the user's rules win on conflict", () async {
      final backend = backendOver([
        [finish],
      ]);
      Directory(
        config.projectWorkspaceDir(project: "my-team"),
      ).createSync(recursive: true);
      File(
        p.join(config.projectWorkspaceDir(project: "my-team"), "AGENTS.md"),
      ).writeAsStringSync("project rules");
      File(config.globalInstructionsFile).writeAsStringSync("global rules");

      await send(
        backend,
        "hi",
        project: "my-team",
        bundledInstructions: "This is a team room.",
        includesUserInstructions: true,
      );

      final system = client.sent.first[1].text;
      // The bundled note is the base.
      expect(system, contains("This is a team room."));
      // The user's files are read on top of it, global then project.
      expect(system, contains("global rules"));
      expect(system, contains("project rules"));
      // The note renders before the files: the project file wins on conflict,
      // rendered last.
      expect(
        system.indexOf("This is a team room."),
        lessThan(system.indexOf("project rules")),
      );
    });

    group("recording the first instruction read", () {
      InstructionRef ref(String path, InstructionKind kind) => InstructionRef(
        path: path,
        kind: kind,
        chars: File(path).readAsStringSync().length,
      );

      /// The reply whose parts record [first]'s read events and say "done" —
      /// the shape a turn's log entry takes.
      Message replyRecording(List<AgentEvent> first) => Message(
        id: "reply-1",
        role: MessageRole.assistant,
        createdAt: sentAt,
        parts: [
          for (final read in first.whereType<InstructionsReadEvent>())
            MessagePart.instructions(files: read.files),
          const MessagePart.text(text: "done", responseId: "r1"),
        ],
      );

      /// The shape `instructions_test.dart` builds: the global file at the data
      /// dir's root, the project's at its workspace root.
      void writeInstructions({bool importsIntoProject = false}) {
        File(config.globalInstructionsFile).writeAsStringSync(
          importsIntoProject ? "see @./notes.md" : "global rules",
        );
        if (importsIntoProject) {
          File(
            p.join(config.projectWorkspaceDir(), "notes.md"),
          ).writeAsStringSync("the notes");
        }
        File(config.projectInstructionsFile()).writeAsStringSync(
          importsIntoProject ? "see @./notes.md" : "project rules",
        );
      }

      test(
        "the first turn records every file it reads, before the response",
        () async {
          final backend = backendOver([
            [finish],
          ]);
          writeInstructions();

          final events = await send(backend, "hi");

          final reads = events.whereType<InstructionsReadEvent>().toList();
          expect(reads, hasLength(1));
          expect(reads.single.files, [
            ref(config.globalInstructionsFile, InstructionKind.global),
            ref(
              p.join(config.projectWorkspaceDir(), "AGENTS.md"),
              InstructionKind.project,
            ),
          ]);
          // The read precedes the first response: the part is the reply's first,
          // and the label renders above the thinking one.
          expect(
            events.indexOf(reads.single),
            lessThan(events.indexOf(events.whereType<ResponseStart>().first)),
          );
        },
      );

      test("a later turn re-reading the same files records nothing", () async {
        final backend = backendOver([
          [finish],
          [finish],
        ]);
        writeInstructions();

        final first = await send(backend, "hi");
        final events = await send(
          backend,
          "again",
          history: [
            userMessage("hi", at: sentAt),
            replyRecording(first),
          ],
        );

        expect(events.whereType<InstructionsReadEvent>(), isEmpty);
        // The files are still in front of the model: recorded once, read every
        // turn.
        expect(client.sent.last[1].text, contains("project rules"));
      });

      test(
        "an import added between turns is the only thing recorded",
        () async {
          final backend = backendOver([
            [finish],
            [finish],
          ]);
          writeInstructions();

          final first = await send(backend, "hi");
          // Between turns the project file gains an import pointing at a new
          // file.
          File(
            p.join(config.projectWorkspaceDir(), "AGENTS.md"),
          ).writeAsStringSync("project rules\nsee @./notes.md");
          File(
            p.join(config.projectWorkspaceDir(), "notes.md"),
          ).writeAsStringSync("the notes");

          final events = await send(
            backend,
            "again",
            history: [
              userMessage("hi", at: sentAt),
              replyRecording(first),
            ],
            memory: MemorySettings(imports: true),
          );

          final reads = events.whereType<InstructionsReadEvent>().toList();
          expect(reads, hasLength(1));
          expect(reads.single.files, [
            ref(
              p.join(config.projectWorkspaceDir(), "notes.md"),
              InstructionKind.imported,
            ),
          ]);
        },
      );

      test("a read that pulls a nested AGENTS.md in records it, and the "
          "rendered block still reaches the model", () async {
        final backend = backendOver([
          [readCall("sub/notes.txt")],
          [finish],
        ]);
        writeInstructions();
        // The chat's own workspace is where the file the model reads sits, and
        // `sub/` above it is where its AGENTS.md was reached through.
        final sub = p.join(config.workspaceDir(chatId), "sub");
        Directory(sub).createSync(recursive: true);
        File(p.join(sub, "AGENTS.md")).writeAsStringSync("sub rules");
        File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

        final events = await send(backend, "read it");

        final nested = events
            .whereType<InstructionsReadEvent>()
            .skip(1)
            .toList();
        expect(nested, hasLength(1));
        expect(nested.single.files, [
          ref(p.join(sub, "AGENTS.md"), InstructionKind.directory),
        ]);
        // The block rides the result, the only route nested instructions reach
        // the model by: the read's numbered lines first, then the instructions.
        final result = events.whereType<ToolResultEvent>().first.result;
        expect(
          result.output,
          "1: the contents\n"
          "\n\n"
          "${renderInstructions([InstructionFile(path: p.join(sub, "AGENTS.md"), kind: InstructionKind.directory, content: "sub rules")])}",
        );
      });

      test(
        "a note the user's files follow leaves a read's nested ones",
        () async {
          final backend = backendOver([
            [readCall("sub/notes.txt")],
            [finish],
          ]);
          final sub = p.join(config.workspaceDir(chatId), "sub");
          Directory(sub).createSync(recursive: true);
          File(p.join(sub, "AGENTS.md")).writeAsStringSync("sub rules");
          File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

          final events = await send(
            backend,
            "read it",
            bundledInstructions: "This is an offline copy.",
            includesUserInstructions: true,
          );

          final result = events.whereType<ToolResultEvent>().first.result;
          expect(result.output, contains("sub rules"));
        },
      );

      test("reading the same nested file again in a later turn records "
          "nothing", () async {
        final backend = backendOver([
          [readCall("sub/notes.txt")],
          [finish],
          [readCall("sub/notes.txt")],
          [finish],
        ]);
        writeInstructions();
        final sub = p.join(config.workspaceDir(chatId), "sub");
        Directory(sub).createSync(recursive: true);
        File(p.join(sub, "AGENTS.md")).writeAsStringSync("sub rules");
        File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

        final first = await send(backend, "read it");
        final events = await send(
          backend,
          "again",
          history: [
            userMessage("hi", at: sentAt),
            replyRecording(first),
          ],
        );

        expect(events.whereType<InstructionsReadEvent>(), isEmpty);
        expect(
          events.whereType<ToolResultEvent>().first.result.output,
          "1: the contents\n",
          reason:
              "the first turn's result still holds the rules, so a second "
              "copy would be context spent on nothing",
        );
      });

      test("after a compaction the rules come back with the next read "
          "that reaches them", () async {
        final backend = backendOver([
          [readCall("sub/notes.txt")],
          [finish],
          [readCall("sub/notes.txt")],
          [finish],
        ]);
        writeInstructions();
        final sub = p.join(config.workspaceDir(chatId), "sub");
        Directory(sub).createSync(recursive: true);
        File(p.join(sub, "AGENTS.md")).writeAsStringSync("sub rules");
        File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

        final first = await send(backend, "read it");
        final reply = replyRecording(first);
        final events = await send(
          backend,
          "again",
          history: [
            userMessage("hi", at: sentAt),
            reply,
          ],
          compactions: [
            ConversationCompaction(upToMessageId: reply.id, summary: "read"),
          ],
        );

        expect(events.whereType<InstructionsReadEvent>().skip(1).single.files, [
          ref(p.join(sub, "AGENTS.md"), InstructionKind.directory),
        ]);
        expect(
          events.whereType<ToolResultEvent>().first.result.output,
          contains("sub rules"),
        );
      });

      test(
        "large rules files load whole and reach the context usage",
        () async {
          final backend = backendOver([
            [readCall("sub/notes.txt")],
            [finish],
            [finish],
          ]);
          final project = config.projectInstructionsFile();
          final projectRules = "p" * (largeInstructionChars + 1);
          File(project).writeAsStringSync(projectRules);
          final sub = p.join(config.workspaceDir(chatId), "sub");
          Directory(sub).createSync(recursive: true);
          final nested = p.join(sub, "AGENTS.md");
          final nestedRules = "n" * 60000;
          File(nested).writeAsStringSync(nestedRules);
          File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

          final events = await send(backend, "read it");

          expect(client.sent.first[1].text, contains(projectRules));
          expect(client.sent[1].last.text, contains(nestedRules));
          final large = [
            ref(project, InstructionKind.project),
            ref(nested, InstructionKind.directory),
          ];
          expect(
            events.whereType<ContextEvent>().last.usage.largeInstructions,
            large,
          );

          final next = await send(
            backend,
            "again",
            history: [
              userMessage("read it", at: sentAt),
              replyRecording(events),
            ],
          );
          expect(
            next.whereType<ContextEvent>().last.usage.largeInstructions,
            unorderedEquals(large),
          );
        },
      );

      test(
        "instructions a model has no room for end the turn unasked",
        () async {
          final backend = backendOver([
            [finish],
          ]);
          await SettingsRepo(AppData(config)).write(
            SettingKeys.totalContext,
            32000,
            SettingAddress.app(SettingsOrigin.here),
          );
          final project = File(config.projectInstructionsFile());
          project.writeAsStringSync("p" * 120000);

          final refused = await send(backend, "hi");

          expect(
            refused.whereType<ErrorEvent>().single.message,
            startsWith("This model is too small for your instruction files."),
          );
          expect(client.sent, isEmpty);

          project.writeAsStringSync("project rules");
          final answered = await send(backend, "hi");

          expect(answered.whereType<ErrorEvent>(), isEmpty);
          expect(client.sent, hasLength(1));
        },
      );

      test("a file read before a resume can be written after it", () async {
        // A resume rebuilds the session from the log, as the step limit's
        // Continue and a stopped turn's carry-on both do; the read the model
        // made a step ago still stands.
        final backend = backendOver([
          [readCall("notes.txt")],
          [finish],
          [writeCall("notes.txt", "rewritten")],
          [finish],
        ]);
        final notes = p.join(config.workspaceDir(chatId), "notes.txt");
        Directory(p.dirname(notes)).createSync(recursive: true);
        File(notes).writeAsStringSync("the contents");

        final first = await send(backend, "read it");
        final events = await resuming(backend, [
          userMessage("read it", at: sentAt),
          replyRecording(first),
        ]);

        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.exceptionInfo, isNull);
        expect(File(notes).readAsStringSync(), "rewritten");
      });

      test("reading a directory lists it", () async {
        final backend = backendOver([
          [readCall("sub")],
          [finish],
        ]);
        final sub = p.join(config.workspaceDir(chatId), "sub");
        Directory(p.join(sub, "inner")).createSync(recursive: true);
        File(p.join(sub, "notes.txt")).writeAsStringSync("the contents");

        final events = await send(backend, "look");

        final result = events.whereType<ToolResultEvent>().first.result;
        expect(result.returnCode, 0);
        expect(result.output, "sub is a directory:\ninner/\nnotes.txt");
      });

      test(
        "a rewind takes the record back, so re-running records again",
        () async {
          final backend = backendOver([
            [finish],
            [finish],
          ]);
          writeInstructions();

          await send(backend, "hi");
          // The history of the rewound conversation: the prompt and a reply
          // that never carried the part, which is what a rewind past it leaves.
          final events = await send(
            backend,
            "again",
            history: [
              userMessage("hi", at: sentAt),
              replyRecording(const []),
            ],
          );

          final reads = events.whereType<InstructionsReadEvent>().toList();
          expect(reads, hasLength(1));
          expect(reads.single.files, hasLength(2));
        },
      );

      test("a retry round re-running the load is not recorded twice", () async {
        // The retry (the controller's half — here the caller drives it)
        // re-enters `resumeTurn` over a history holding the first round's
        // part, so the second send's claim set already names every file.
        final backend = backendOver([
          [finish],
          [finish],
        ]);
        client.failures[0] = const LlmException("blip", retryable: true);
        writeInstructions();

        final first = await send(backend, "hi");
        expect(first.whereType<InstructionsReadEvent>(), hasLength(1));

        final events = await resuming(backend, [
          userMessage("hi", at: sentAt),
          replyRecording(first),
        ]);

        expect(events.whereType<InstructionsReadEvent>(), isEmpty);
      });

      test("a ! command records nothing", () async {
        final bypass = backendOver([], respond: (_) => ok(""));
        writeInstructions();
        Directory(config.workspaceDir(chatId)).createSync(recursive: true);

        final events = await send(bypass, "!pwd");

        expect(events.whereType<InstructionsReadEvent>(), isEmpty);
        expect(events.whereType<ShellRunEvent>(), hasLength(1));
      });

      test("a bundled note without the user's files records nothing", () async {
        final backend = backendOver([
          [finish],
        ]);
        writeInstructions();

        final events = await send(
          backend,
          "hi",
          project: "anonymous",
          sharedWorkspace: false,
          bundledInstructions: "This is an anonymous chat.",
          includesUserInstructions: false,
        );

        expect(events.whereType<InstructionsReadEvent>(), isEmpty);
      });

      test(
        "a bundled note that includes the user's files records them",
        () async {
          final backend = backendOver([
            [finish],
          ]);
          Directory(
            config.projectWorkspaceDir(project: "my-team"),
          ).createSync(recursive: true);
          File(
            p.join(config.projectWorkspaceDir(project: "my-team"), "AGENTS.md"),
          ).writeAsStringSync("project rules");
          File(config.globalInstructionsFile).writeAsStringSync("global rules");

          final events = await send(
            backend,
            "hi",
            project: "my-team",
            bundledInstructions: "This is a team room.",
            includesUserInstructions: true,
          );

          final reads = events.whereType<InstructionsReadEvent>().toList();
          expect(reads, hasLength(1));
          expect(reads.single.files, hasLength(2));
          // The bundled note itself is not a file read, so it is not in the
          // record.
          expect(
            reads.single.files.where((f) => f.kind == InstructionKind.bundled),
            isEmpty,
          );
        },
      );
    });

    test("relevant memories are recalled into the turn", () async {
      final backend = backendOver([
        [finish],
      ]);
      final store = MemoryStore(const LocalFileSystem(), config.memoryDir());
      await store.add("the user likes code formatted with tabs");
      await store.add("notes about the weather");

      await send(
        backend,
        "how should the code be formatted",
        memory: MemorySettings(autoMemory: true, memoryDir: config.memoryDir()),
      );

      final system = client.sent.first[1].text;
      expect(system, contains("Recalled memories"));
      expect(system, contains("the user likes code formatted with tabs"));
      // The other memory shares only a word the recalled one has too, which is
      // not specific enough: it is on the index's line, nowhere else.
      expect(system.split("notes about the weather").length - 1, 1);
    });

    test("no recall section when the recall gate is off", () async {
      final backend = backendOver([
        [finish],
      ]);
      final store = MemoryStore(const LocalFileSystem(), config.memoryDir());
      await store.add("the user likes code formatted with tabs");

      await send(
        backend,
        "how should the code be formatted",
        memory: MemorySettings(
          autoMemory: true,
          recall: false,
          memoryDir: config.memoryDir(),
        ),
      );

      expect(client.sent.first[1].text, isNot(contains("Recalled memories")));
    });

    test(
      "pinned memories reach the turn in full, the rest as an index",
      () async {
        final backend = backendOver([
          [finish],
        ]);
        final store = MemoryStore(const LocalFileSystem(), config.memoryDir());
        await store.add("the user likes code formatted with tabs");
        await store.add("the codebase is called Entoli");
        final standing = await store.add("the deploy key rotates every month");
        await store.pin(standing.id);

        await send(
          backend,
          "unrelated question",
          memory: MemorySettings(
            autoMemory: true,
            memoryDir: config.memoryDir(),
          ),
        );

        final system = client.sent.first[1].text;
        expect(system, contains("Pinned memories"));
        expect(system, contains("the deploy key rotates every month"));
        expect(system, contains("Memory index"));
        expect(system, contains("the user likes code formatted with tabs"));
        expect(system, contains("the codebase is called Entoli"));
        // The pinned one is in the block, not in the index: one place for it.
        expect(
          system.split("the deploy key rotates every month").length - 1,
          1,
        );
      },
    );

    test("no pinned or index section while the recall gate is off", () async {
      final backend = backendOver([
        [finish],
      ]);
      final store = MemoryStore(const LocalFileSystem(), config.memoryDir());
      final standing = await store.add("the deploy key rotates every month");
      await store.pin(standing.id);

      await send(
        backend,
        "unrelated question",
        memory: MemorySettings(
          autoMemory: true,
          recall: false,
          memoryDir: config.memoryDir(),
        ),
      );

      final system = client.sent.first[1].text;
      expect(system, isNot(contains("Pinned memories")));
      expect(system, isNot(contains("Memory index")));
    });

    test("a chat in a project works in that project's directories", () async {
      final backend = backendOver([
        [finish],
      ]);
      await backend
          .sendPrompt(
            ConversationRef.chat(chatId),
            participant: "athena",
            userMessage("hi", at: sentAt),
            settings: const TurnSettings(
              model: "fake-model",
              provider: "fake",
              project: "work",
              approveMode: ApproveMode.never,
            ),
          )
          .toList();

      final system = client.sent.first[1].text;
      expect(system, contains(config.workspaceDir(chatId, project: "work")));
      expect(system, contains(config.projectWorkspaceDir(project: "work")));
      expect(
        Directory(config.projectWorkspaceDir(project: "work")).existsSync(),
        isTrue,
      );
    });

    // `bash` runs its text as typed, so `project:` there is a directory name;
    // the prompt says which form goes where.
    test("the workspace prompt names the variables for commands and the "
        "prefixes for the file tools", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi");

      final system = client.sent.first[1].text;
      expect(system, contains(r"`$ENTOLI_CHAT_WORKSPACE`"));
      expect(system, contains(r"`$ENTOLI_PROJECT_WORKSPACE`"));
      expect(system, contains("they take `chat:` and `project:` instead"));
    });

    // A project that does not share a workspace: the prompt names the chat's
    // own workspace and nothing of a shared one.
    test("a turn with no shared workspace is told nothing of one", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi", project: "anonymous", sharedWorkspace: false);

      final workspace = config.workspaceDir(chatId, project: "anonymous");
      final system = client.sent.first[1].text;
      expect(system, contains(workspace));
      expect(system, isNot(contains("shared with every other")));
    });

    // A project's takeaways are the same machinery a headless turn uses to drop
    // `ask` and `task`: one value, so the prompt and the tool list cannot
    // disagree. A capability a project takes away is not named in the prompt.
    test("a disabled capability is not named in the prompt", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi", disabled: {AgentCapability.task});

      final system = client.sent.first[0].text;
      expect(system, isNot(contains("to delegate a task to a sub-agent")));
    });
  });

  group("commands and agents", () {
    PromptLibrary libraryWith(CompletionKind kind, String name, String body) =>
        PromptLibrary([
          PromptDocument.parse(kind, name, "---\ndescription: d\n---\n\n$body"),
        ]);

    test("/name expands to the command's template", () async {
      final asWritten = libraryWith(
        CompletionKind.skill,
        "review",
        "Review this:\n\n\$ARGUMENTS",
      );
      final backend = backendOver([
        [finish],
      ], library: asWritten);
      await send(
        backend,
        "/review the parser",
        references: promptReferences("/review the parser", asWritten),
      );

      expect(client.sent.first[2].text, contains("Review this:\n\nthe parser"));
      expect(client.sent.first[2].text, isNot(contains(r"$ARGUMENTS")));
    });

    group("a skill's {{#signed}} block", () {
      const trailer = "Co-authored-by: Entoli";
      final signedSkill = libraryWith(
        CompletionKind.skill,
        "ship",
        "Commit.\n{{#signed}}$trailer\n{{/signed}}Push.",
      );

      test("is kept by default", () async {
        final backend = backendOver([
          [finish],
        ], library: signedSkill);
        await send(
          backend,
          "/ship",
          references: promptReferences("/ship", signedSkill),
        );

        expect(client.sent.first[2].text, contains("Commit.\n$trailer\nPush."));
      });

      test("is dropped with Made using Entoli off", () async {
        final backend = backendOver([
          [finish],
        ], library: signedSkill);
        await send(
          backend,
          "/ship",
          references: promptReferences("/ship", signedSkill),
          madeUsingEntoli: false,
        );

        expect(client.sent.first[2].text, contains("Commit.\nPush."));
        expect(client.sent.first[2].text, isNot(contains("signed")));
      });

      test("is dropped from what the skill tool hands over too", () async {
        final backend = backendOver([
          [
            fileCall("skill", {"skill": "ship"}),
          ],
          [finish],
        ], library: signedSkill);
        await send(backend, "ship it", madeUsingEntoli: false);

        final result =
            (jsonDecode(client.sent[1].last.text) as Map)["output"] as String;
        expect(result, contains("Commit.\nPush."));
        expect(result, isNot(contains(trailer)));
      });
    });

    group("the turn prompt's credit trailer", () {
      test("rides the turn prompt, not a skill", () async {
        final backend = backendOver([
          [finish],
        ]);
        await send(backend, "hi");

        expect(client.sent.first[1].text, contains(entoliCreditTrailer));
      });

      test("is left out with Made using Entoli off", () async {
        final backend = backendOver([
          [finish],
        ]);
        await send(backend, "hi", madeUsingEntoli: false);

        expect(client.sent.first[1].text, isNot(contains(entoliCreditTrailer)));
      });
    });

    test("a command with no placeholder gets its arguments appended", () async {
      final asWritten = libraryWith(
        CompletionKind.skill,
        "commit",
        "Commit what changed.",
      );
      final backend = backendOver([
        [finish],
      ], library: asWritten);
      await send(
        backend,
        "/commit only the tests",
        references: promptReferences("/commit only the tests", asWritten),
      );

      expect(client.sent.first[2].text, contains("Commit what changed."));
      expect(client.sent.first[2].text, contains("only the tests"));
    });

    test(
      "a name the library does not know is left as the prose it probably is",
      () async {
        final backend = backendOver(
          [
            [finish],
          ],
          library: libraryWith(CompletionKind.skill, "review", "Review this."),
        );
        await send(backend, "/etc/hosts is where?");

        expect(client.sent.first[2].text, contains("/etc/hosts is where?"));
      },
    );

    test(
      "@name hands the work to that agent rather than wearing its prompt",
      () async {
        final asWritten = libraryWith(
          CompletionKind.agent,
          "researcher",
          "You only read.",
        );
        final backend = backendOver([
          [finish],
        ], library: asWritten);
        await send(
          backend,
          "@researcher where is the parser?",
          references: promptReferences(
            "@researcher where is the parser?",
            asWritten,
          ),
        );

        expect(client.sent.first[1].text, contains("@researcher"));
        expect(client.sent.first[1].text, contains("`task`"));
        expect(
          client.sent.first.map((m) => m.text).join(),
          isNot(contains("You only read.")),
        );
        expect(
          client.sent.first[2].text,
          contains("@researcher where is the parser?"),
        );
      },
    );

    test("a command edited since reads as the library has it now", () async {
      final asWritten = libraryWith(
        CompletionKind.skill,
        "review",
        "Look hard at:\n\n\$ARGUMENTS",
      );
      final backend = backendOver([
        [finish],
      ], library: libraryWith(CompletionKind.skill, "review", "REWRITTEN"));
      await send(
        backend,
        "/review the parser",
        references: promptReferences("/review the parser", asWritten),
      );

      expect(client.sent.first[2].text, contains("REWRITTEN"));
      expect(client.sent.first[2].text, isNot(contains("Look hard at")));
    });

    test("a command deleted since is left as what was typed", () async {
      final asWritten = libraryWith(
        CompletionKind.skill,
        "review",
        "Review this.",
      );
      final backend = backendOver([
        [finish],
      ]);
      await send(
        backend,
        "/review the parser",
        references: promptReferences("/review the parser", asWritten),
      );

      expect(client.sent.first[2].text, contains("/review the parser"));
      expect(client.sent.first[2].text, isNot(contains("Review this.")));
    });

    test(
      "a resumed turn is still handed to the agent its message named",
      () async {
        final asWritten = libraryWith(
          CompletionKind.agent,
          "researcher",
          "You only read.",
        );
        final backend = backendOver([
          [finish],
        ], library: asWritten);
        // Resumed rather than sent: the `@agent` is read off the message that
        // started the turn, which is where its record is.
        await resuming(backend, [
          userMessage(
            "@researcher where is the parser?",
            at: sentAt,
            references: promptReferences(
              "@researcher where is the parser?",
              asWritten,
            ),
          ),
          Message(
            id: "m2",
            role: MessageRole.assistant,
            createdAt: sentAt,
            parts: const [MessagePart.text(text: "part way", responseId: "r1")],
          ),
        ]);

        expect(client.sent.first[1].text, contains("@researcher"));
      },
    );

    test("an email address is not a mention", () async {
      final backend = backendOver(
        [
          [finish],
        ],
        library: libraryWith(CompletionKind.agent, "example", "You only read."),
      );
      await send(backend, "write to me@example.com");

      expect(
        client.sent.first.map((m) => m.text).join(),
        isNot(contains("You only read.")),
      );
    });
  });

  group("running a command yourself", () {
    test("a ! message runs the command and never reaches a model", () async {
      final backend = backendOver(
        [],
        respond: (c) => c.startsWith("cat")
            ? const ShellResult(returnCode: 2, output: "no such file")
            : ok("hello\n"),
      );
      final events = await send(backend, "!echo hello");

      expect(shell.ran, ["echo hello"]);
      expect(client.sent, isEmpty);
      final run = events.whereType<ShellRunEvent>().single.run;
      expect(
        (run.command, run.returnCode, run.output),
        ("echo hello", 0, "hello\n"),
      );
      // What it exited with comes back with it, whatever the code.
      final failing = await send(backend, "!cat nothing");
      expect(failing.whereType<ShellRunEvent>().single.run.returnCode, 2);
      expect(events.last, isA<DoneEvent>());
    });

    test("the command is what follows the bang, with the space gone", () async {
      final backend = backendOver([], respond: (_) => ok(""));
      await send(backend, "!  ls -la  ");

      expect(shell.ran, ["ls -la"]);
    });

    test("a bang anywhere but the front is prose", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "what does !! do?");

      expect(shell.ran, isEmpty);
      expect(client.sent, hasLength(1));
    });

    // The point of running the command yourself: it is not a model's to
    // approve or to be configured for.
    test(
      "nothing is asked about, since the user typed it themselves",
      () async {
        final backend = backendOver([], respond: (_) => ok(""));
        final events = await asking(backend, "!rm -rf build").toList();

        expect(shell.ran, ["rm -rf build"]);
        expect(events.whereType<ApprovalRequestEvent>(), isEmpty);
      },
    );

    test("a chat with no provider can still run one", () async {
      final backend = backendOver([], respond: (_) => ok("out"));
      final events = await send(backend, "!ls", provider: null, model: null);

      expect(shell.ran, ["ls"]);
      expect(events.whereType<ErrorEvent>().map((e) => e.message), isEmpty);
    });

    test(
      "it runs in the chat's own workspace, with the project's for a home",
      () async {
        final backend = backendOver([], respond: (_) => ok(""));
        await send(backend, "!pwd");

        expect(shell.cwds, [config.workspaceDir(chatId)]);
        expect(shell.homes, [config.projectWorkspaceDir()]);
        expect(Directory(config.workspaceDir(chatId)).existsSync(), isTrue);

        // Where no workspace is shared, the chat's own is the home too.
        await send(
          backend,
          "!pwd",
          project: "anonymous",
          sharedWorkspace: false,
        );
        final workspace = config.workspaceDir(chatId, project: "anonymous");
        expect(shell.cwds.last, workspace);
        expect(shell.homes.last, workspace);
      },
    );

    test("stopping the turn kills the command", () async {
      final backend = backendOver([]);
      shell.hang.add("sleep 100");

      final turn = asking(backend, "!sleep 100").toList();
      await untilPending(
        "the command",
        () async =>
            shell.ran.contains("sleep 100") ? const [true] : const <bool>[],
      );
      await backend.abort(ConversationRef.chat(chatId));
      await turn.timeout(const Duration(seconds: 5));

      expect(shell.killed, ["sleep 100"]);
    });

    test("stopping the turn keeps what the command printed", () async {
      final backend = backendOver([]);
      shell.hang.add("sleep 100");
      shell.killedOutput = "hello\n";

      final turn = asking(backend, "!sleep 100").toList();
      await untilPending(
        "the command",
        () async =>
            shell.ran.contains("sleep 100") ? const [true] : const <bool>[],
      );
      await backend.abort(ConversationRef.chat(chatId));
      final events = await turn.timeout(const Duration(seconds: 5));

      expect(events.whereType<ShellRunEvent>().single.run.output, "hello\n");
      expect(events.whereType<DoneEvent>().single.aborted, isTrue);
    });

    test("stopping an agent's command keeps what it printed", () async {
      final backend = backendOver([
        [bashCall("sleep 100")],
      ]);
      shell.hang.add("sleep 100");
      shell.killedOutput = "hello\n";

      final turn = asking(
        backend,
        "hi",
        approveMode: ApproveMode.never,
      ).toList();
      await untilPending(
        "the command",
        () async =>
            shell.ran.contains("sleep 100") ? const [true] : const <bool>[],
      );
      await backend.abort(ConversationRef.chat(chatId));
      final events = await turn.timeout(const Duration(seconds: 5));

      expect(
        events.whereType<ToolResultEvent>().single.result.output,
        contains("hello"),
      );
      expect(events.whereType<DoneEvent>().single.aborted, isTrue);
    });

    test("the next turn's model is told what ran and how it ended", () async {
      final backend = backendOver([
        [finish],
      ], respond: (_) => ok("hello\n"));
      await send(backend, "!echo hello");
      await send(backend, "what did that say?");

      final sent = client.sent.single.map((m) => m.text).join("\n");
      expect(sent, contains("echo hello"));
      expect(sent, contains('"returncode": 0'));
    });

    test(
      "an ordinary chat carried on after a restart is the one that was left",
      () async {
        // The same invariant the `!` turn below keeps, for every other turn: a
        // chat reopened or regenerated has to send the text that was sent
        // before, or the on-device KV cache misses. See "The projection" in
        // `packages/entoli_core/lib/model/projection.md`.
        final live = backendOver([
          [finish],
          [finish],
        ]);
        await send(live, "first");
        await send(live, "second");
        final held = client.sent.last.map((m) => (m.role, m.text)).toList();

        final restarted = backendOver([
          [finish],
        ]);
        await send(
          restarted,
          "second",
          history: [
            Message(
              id: "m1",
              role: MessageRole.user,
              addressees: const ["@athena"],
              createdAt: sentAt,
              parts: const [MessagePart.text(text: "first")],
            ),
            Message(
              id: "m2",
              role: MessageRole.assistant,
              author: "@athena",
              createdAt: sentAt,
              parts: const [MessagePart.text(text: "done", responseId: "r1")],
            ),
          ],
        );

        expect(client.sent.single.map((m) => (m.role, m.text)), held);
      },
    );

    // A tool's outcome was worded twice — the turn's own and the log's —
    // and for the file tools the two differed, so a chat diverged on reopen.
    test(
      "a tool result reads the same live as it does after a restart",
      () async {
        final live = backendOver([
          [
            fileCall("read", {"path": "notes.txt"}),
          ],
          [finish],
        ]);
        await send(live, "what is in notes.txt?");
        final answered = client.sent.last.singleWhere(
          (m) => m.role == LlmRole.tool,
        );

        final restarted = backendOver([
          [finish],
        ]);
        await send(
          restarted,
          "and now?",
          history: [
            userMessage("what is in notes.txt?", at: sentAt),
            Message(
              id: "m2",
              role: MessageRole.assistant,
              createdAt: sentAt,
              parts: const [
                MessagePart.toolCall(
                  toolCall: ToolCall(
                    id: "file-1",
                    name: "read",
                    argumentsJson: '{"path":"notes.txt"}',
                  ),
                  responseId: "r1",
                ),
                MessagePart.toolResult(
                  result: ToolResult(
                    callId: "file-1",
                    returnCode: -1,
                    output: "",
                    exceptionInfo: "File not found: notes.txt",
                  ),
                ),
              ],
            ),
          ],
        );
        final rebuilt = client.sent.last.singleWhere(
          (m) => m.role == LlmRole.tool,
        );

        expect(answered.text, contains("File not found: notes.txt"));
        expect(rebuilt.text, answered.text);
      },
    );

    // The live session is filled as the command finishes and a reload builds
    // the same exchange out of the log. Attached, because what is named to the
    // model is what a hand-written session line would get wrong.
    test(
      "a chat carried on after a restart is the one that was left",
      () async {
        final live = backendOver([
          [finish],
        ], respond: (_) => ok("hello\n"));
        await send(
          live,
          "!echo hello",
          files: const [
            MessagePart.file(
              resource: "r1",
              filename: "notes.txt",
              mimeType: "text/plain",
            ),
          ],
        );
        await send(live, "what did that say?");
        final held = client.sent.single.map((m) => (m.role, m.text)).toList();

        final restarted = backendOver([
          [finish],
        ], respond: (_) => ok("hello\n"));
        await send(
          restarted,
          "what did that say?",
          history: [
            Message(
              id: "m1",
              role: MessageRole.user,
              addressees: const ["@athena"],
              createdAt: sentAt,
              parts: const [
                MessagePart.file(
                  resource: "r1",
                  filename: "notes.txt",
                  mimeType: "text/plain",
                ),
                MessagePart.text(text: "!echo hello"),
              ],
            ),
            Message(
              id: "m2",
              role: MessageRole.assistant,
              author: "@athena",
              createdAt: sentAt,
              parts: const [
                MessagePart.shellRun(
                  command: "echo hello",
                  returnCode: 0,
                  output: "hello\n",
                ),
              ],
            ),
          ],
        );

        expect(client.sent.single.map((m) => (m.role, m.text)), held);
        expect(held.map((m) => m.$2).join("\n"), contains("notes.txt"));
      },
    );
  });

  group("approvals", () {
    test("a pending one is offered until it is answered", () async {
      final backend = backendOver([
        [bashCall("rm -rf build")],
        [finish],
      ]);

      final events = <AgentEvent>[];
      final turn = asking(backend, "clean").forEach(events.add);

      // The banner's arrival is the turn's own async hop; polled, not beaten.
      final pending = await untilPending(
        "the approval",
        () => backend.pendingApprovals(chatId),
      );
      expect(pending.single.toolName, "bash");
      expect(pending.single.argumentsJson, contains("rm -rf build"));

      await backend.respondApproval(
        chatId,
        pending.single.id,
        ApprovalResponse.allow,
      );
      await turn;

      expect(shell.ran, contains("rm -rf build"));
      expect(await backend.pendingApprovals(chatId), isEmpty);
    });

    test("denying it stops the command without stopping the turn", () async {
      final backend = backendOver([
        [bashCall("rm -rf /")],
        [finish],
      ]);

      final turn = asking(backend, "clean").toList();
      final first = (await untilPending(
        "the approval",
        () => backend.pendingApprovals(chatId),
      )).single;
      await backend.respondApproval(chatId, first.id, ApprovalResponse.deny);
      final events = await turn;

      expect(shell.ran, isNot(contains("rm -rf /")));
      expect(events.last, isA<DoneEvent>());
    });

    test("an answer that beats the agent to it is not lost", () async {
      final backend = backendOver([
        [bashCall("ls")],
        [finish],
      ]);

      // The banner is on screen the moment the event is forwarded, which is a
      // turn of the loop before the agent gets round to waiting on it.
      await asking(backend, "list").listen((event) {
        if (event is ApprovalRequestEvent) {
          backend.respondApproval(
            chatId,
            event.approval.id,
            ApprovalResponse.allow,
          );
        }
      }).asFuture<void>();

      expect(shell.ran, ["ls"]);
    });

    test(
      "aborting answers what was still on screen, so nothing is left waiting",
      () async {
        final backend = backendOver([
          [bashCall("rm -rf build")],
        ]);

        final turn = asking(backend, "clean").toList();
        expect(
          await untilPending(
            "The approval",
            () async => await backend.pendingApprovals(chatId),
          ),
          hasLength(1),
        );

        await backend.abort(ConversationRef.chat(chatId));
        await turn.timeout(const Duration(seconds: 5));

        expect(shell.ran, isEmpty);
        expect(await backend.pendingApprovals(chatId), isEmpty);
      },
    );
  });

  group("questions", () {
    final askWhich = askCall({
      "questions": [
        {
          "question": "Which database?",
          "options": [
            {"label": "Postgres"},
            {"label": "SQLite"},
          ],
        },
      ],
    });

    test(
      "one is offered until it is answered, and the answer reaches the model",
      () async {
        final backend = backendOver([
          [askWhich],
          [finish],
        ]);

        final turn = asking(
          backend,
          "set up storage",
          approveMode: ApproveMode.never,
        ).toList();

        final pending = (await untilPending(
          "The question",
          () => backend.pendingQuestions(chatId),
        )).single;
        expect(pending.questions.single.question, "Which database?");

        await backend.respondQuestions(chatId, pending.id, ["Postgres"]);
        await turn;

        expect(backend.pendingQuestions(chatId), isEmpty);
        expect(
          client.sent[1].firstWhere((m) => m.toolCallId == pending.id).text,
          contains("Postgres"),
        );
      },
    );

    test("an answer that beats the agent to it is not lost", () async {
      final backend = backendOver([
        [askWhich],
        [finish],
      ]);

      await asking(
        backend,
        "set up storage",
        approveMode: ApproveMode.never,
      ).listen((event) {
        if (event is QuestionRequestEvent) {
          backend.respondQuestions(chatId, event.request.id, ["SQLite"]);
        }
      }).asFuture<void>();

      expect(client.sent[1].map((m) => m.text).join(), contains("SQLite"));
    });

    test(
      "aborting answers what was on screen, so nothing is left waiting",
      () async {
        final backend = backendOver([
          [askWhich],
        ]);

        final turn = asking(
          backend,
          "set up storage",
          approveMode: ApproveMode.never,
        ).toList();
        await untilPending(
          "The question",
          () => backend.pendingQuestions(chatId),
        );

        await backend.abort(ConversationRef.chat(chatId));
        await turn.timeout(const Duration(seconds: 5));

        expect(backend.pendingQuestions(chatId), isEmpty);
      },
    );
  });

  group("which turns are running", () {
    test("a chat is listed for the whole of its turn", () async {
      final backend = backendOver([
        [finish],
      ]);
      final seen = <Set<String>>[];
      backend.runningTurns.addListener(
        () => seen.add(backend.runningTurns.value),
      );

      var listedAtTheEnd = false;
      await for (final event in backend.sendPrompt(
        ConversationRef.chat(chatId),
        participant: "athena",
        userMessage("hi", at: sentAt),
        settings: const TurnSettings(
          model: "fake-model",
          provider: "fake",
          approveMode: ApproveMode.never,
        ),
      )) {
        // The listener writing the turn's closing records is still reading this
        // stream, so the hold has to outlast the last event rather than the
        // agent that produced it.
        if (event is DoneEvent) {
          listedAtTheEnd = backend.runningTurns.value.contains(chatId);
        }
      }

      expect(listedAtTheEnd, isTrue);
      // Only now: the drop is deliberately after the stream closes, so it lands
      // a microtask behind the reader that has just finished with it.
      await waitFor(() => seen.length == 2, what: "the chat's drop");
      expect(seen, [
        {chatId},
        <String>{},
      ]);
    });

    test("a turn starts only once listened to, so a caller stopped before "
        "it listened leaves nothing running", () async {
      final backend = backendOver([
        [finish],
      ]);

      final turn = asking(backend, "hi");

      expect(backend.runningTurns.value, isEmpty);
      expect(client.calls, isEmpty);
      expect(await turn.last, isA<DoneEvent>());
    });

    test(
      "aborting says so on the way out, so the turn is not logged as done",
      () async {
        final backend = backendOver([
          [bashCall("touch marker")],
        ]);
        final events = <AgentEvent>[];
        final turn = asking(
          backend,
          "hi",
          approveMode: ApproveMode.ask,
        ).listen(events.add);
        await untilPending(
          "the approval",
          () => backend.pendingApprovals(chatId),
        );

        await backend.abort(ConversationRef.chat(chatId));
        await turn.cancel();

        expect(events.whereType<DoneEvent>().single.aborted, isTrue);
        expect(backend.runningTurns.value, isEmpty);
      },
    );

    test("aborting a parallel round ends every turn's stream", () async {
      final backend = backendOver([
        [bashCall("rm -rf a")],
        [bashCall("rm -rf b")],
      ]);
      final first = asking(backend, "one").toList();
      final second = asking(backend, "two").toList();
      await untilPending("Both approvals", () async {
        final pending = await backend.pendingApprovals(chatId);
        return pending.length == 2 ? pending : const <ToolApproval>[];
      });

      await backend.abort(ConversationRef.chat(chatId));
      final ended = await Future.wait([
        first,
        second,
      ]).timeout(const Duration(seconds: 5));

      for (final events in ended) {
        expect(events.whereType<DoneEvent>().last.aborted, isTrue);
      }
      expect(backend.openTurnStreams, 0);
    });

    test("a finished turn drops its stream", () async {
      final backend = backendOver([
        [finish],
      ]);
      await asking(backend, "hi", approveMode: ApproveMode.never).toList();

      await waitFor(() => backend.openTurnStreams == 0, what: "the drop");
    });

    test("a chat with nothing running is not published again", () async {
      final backend = backendOver([]);
      var notified = 0;
      backend.runningTurns.addListener(() => notified++);

      await backend.abort(ConversationRef.chat("never-ran"));

      expect(notified, 0);
    });

    test("a prompt waiting on the user is published as waiting", () async {
      final backend = backendOver([
        [bashCall("rm -rf build")],
        [finish],
      ]);
      final turn = asking(backend, "clean").forEach((_) {});
      final pending = await untilPending(
        "the approval",
        () => backend.pendingApprovals(chatId),
      );

      expect(backend.chatActivities.value[chatId]?.waiting, isTrue);

      await backend.respondApproval(
        chatId,
        pending.single.id,
        ApprovalResponse.allow,
      );
      expect(backend.chatActivities.value[chatId]?.waiting ?? false, isFalse);

      await turn;
    });
  });

  group("sessions", () {
    // Stopped while auto mode's classifier was still answering, the old turn
    // used to wake when it did: run the command, and write itself into the
    // session the resent turn had rebuilt — a RangeError on its next step.
    test("a turn stopped mid-classification stops there", () async {
      final verdict = Completer<void>();
      final judge = FakeLlmClient([
        [
          const LlmCompletion(
            message: LlmMessage(role: LlmRole.assistant, text: "allow"),
          ),
        ],
        [
          const LlmCompletion(
            message: LlmMessage(role: LlmRole.assistant, text: "ask"),
          ),
        ],
      ]);
      final backend = backendOver([
        [bashCall("pdflatex main.tex")],
        [bashCall("rm -rf build", id: "call-2")],
        [finish],
      ], judge: _Held(judge, verdict.future));
      Stream<AgentEvent> auto(
        String text, {
        List<Message> history = const [],
      }) => backend.sendPrompt(
        ConversationRef.chat(chatId),
        participant: "athena",
        userMessage(text, at: sentAt),
        history: history,
        settings: TurnSettings(
          model: "fake-model",
          provider: "fake",
          approveMode: ApproveMode.auto,
          policy: () async => const StandingPermissions(
            classifier: (providerId: "judge", modelId: "judge-model"),
          ),
        ),
      );

      final first = auto("one").toList();
      await untilPending(
        "the classifier",
        () async => judge.sent.isEmpty ? const <bool>[] : const [true],
      );
      await backend.abort(ConversationRef.chat(chatId));
      await first;

      // The resend: the log's thread, with the stopped call unanswered.
      await backend.resetSession(ConversationRef.chat(chatId));
      final second = auto(
        "two",
        history: [
          userMessage("one", at: sentAt),
          Message(
            id: "a1",
            role: MessageRole.assistant,
            createdAt: sentAt,
            parts: const [
              MessagePart.toolCall(
                toolCall: ToolCall(
                  id: "call-1",
                  name: "bash",
                  argumentsJson: '{"command":"pdflatex main.tex"}',
                ),
              ),
            ],
          ),
        ],
      ).toList();
      final pending = await untilPending(
        "the approval",
        () => backend.pendingApprovals(chatId),
      );
      verdict.complete();
      await pumpEvents();
      await backend.respondApproval(
        chatId,
        pending.single.id,
        ApprovalResponse.allow,
      );
      final events = await second;

      expect(shell.ran, ["rm -rf build"]);
      expect(events.whereType<ErrorEvent>().map((e) => e.message), isEmpty);
      expect(client.sent.last.map((m) => m.text).join("\n"), contains("two"));
    });

    test("a reset drops what the session held: the next turn fills from the "
        "history it is sent with", () async {
      final backend = backendOver([
        [finish],
        [finish],
      ]);
      await send(backend, "first");
      await backend.resetSession(ConversationRef.chat(chatId));
      await send(
        backend,
        "and 3+3?",
        history: [
          Message(
            id: "m1",
            role: MessageRole.user,
            createdAt: sentAt,
            parts: const [MessagePart.text(text: "what is 2+2?")],
          ),
          Message(
            id: "m2",
            role: MessageRole.assistant,
            createdAt: sentAt,
            parts: const [MessagePart.text(text: "four")],
            author: "@athena",
          ),
        ],
      );

      final transcript = client.sent.last.map((m) => m.text).join("\n");
      expect(transcript, contains("what is 2+2?"));
      expect(transcript, contains("four"));
      expect(transcript, isNot(contains("first")));
    });

    // Sessions live in memory, so a chat opened after a restart has none —
    // and the model would be answering the next message from nothing.
    test(
      "a chat the backend has never held is filled from its conversation",
      () async {
        final backend = backendOver([
          [finish],
        ]);
        await send(
          backend,
          "and 3+3?",
          history: [
            Message(
              id: "m1",
              role: MessageRole.user,
              createdAt: sentAt,
              parts: const [MessagePart.text(text: "what is 2+2?")],
            ),
            Message(
              id: "m2",
              role: MessageRole.assistant,
              createdAt: sentAt,
              parts: const [MessagePart.text(text: "four")],
            ),
          ],
        );

        expect(
          client.sent.single.map((m) => m.text).join("\n"),
          contains("what is 2+2?"),
        );
      },
    );

    test("one the backend is already holding is left alone", () async {
      final backend = backendOver([
        [finish],
        [finish],
      ]);
      await send(backend, "first");
      await send(
        backend,
        "second",
        history: [
          Message(
            id: "m1",
            role: MessageRole.user,
            createdAt: sentAt,
            parts: const [
              MessagePart.text(text: "somebody else's conversation"),
            ],
          ),
        ],
      );

      final transcript = client.sent.last.map((m) => m.text).join("\n");
      expect(transcript, isNot(contains("somebody else's")));
      expect(transcript, contains("first"));
    });

    // A turn that errored leaves the session behind it, so a resume that only
    // filled an empty one would hand the model those messages twice.
    test(
      "a resume rebuilds the session even when one is already held",
      () async {
        final backend = backendOver([
          [finish],
          [finish],
        ]);
        await send(backend, "count the files");
        await resuming(backend, [
          Message(
            id: "m1",
            role: MessageRole.user,
            createdAt: sentAt,
            parts: const [MessagePart.text(text: "count the files")],
          ),
          Message(
            id: "m2",
            role: MessageRole.assistant,
            createdAt: sentAt,
            parts: const [
              MessagePart.toolCall(
                toolCall: ToolCall(
                  id: "c1",
                  name: "bash",
                  argumentsJson: '{"command":"ls"}',
                ),
              ),
            ],
          ),
        ]);

        final sent = client.sent.last;
        expect(
          sent.where((m) => m.text.contains("count the files")),
          hasLength(1),
        );
        expect(sent.last.text, contains("interrupted before it finished"));
      },
    );

    // Why a turn was resumed is not logged: a session that kept holding it
    // would send later turns a conversation `conv.jsonl` cannot rebuild.
    test("the reason a turn was resumed does not outlive the turn", () async {
      final interrupted = [
        Message(
          id: "m1",
          role: MessageRole.user,
          addressees: const ["@athena"],
          createdAt: sentAt,
          parts: const [MessagePart.text(text: "count the files")],
        ),
        Message(
          id: "m2",
          role: MessageRole.assistant,
          author: "@athena",
          createdAt: sentAt,
          parts: const [MessagePart.text(text: "looking", responseId: "r1")],
        ),
      ];

      final live = backendOver([
        [finish],
        [finish],
      ]);
      await resuming(live, interrupted);
      await send(live, "and now?");
      final held = client.sent.last.map((m) => (m.role, m.text)).toList();

      final restarted = backendOver([
        [finish],
      ]);
      await send(
        restarted,
        "and now?",
        history: [
          interrupted.first,
          interrupted.last.copyWith(
            parts: [
              ...interrupted.last.parts,
              const MessagePart.text(text: "done", responseId: "r2"),
            ],
          ),
        ],
      );

      expect(
        held.map((m) => m.$2).join("\n"),
        isNot(contains("interrupted before it finished")),
      );
      expect(client.sent.last.map((m) => (m.role, m.text)), held);
    });

    test("a rewound turn names the files it is not resending", () async {
      final backend = backendOver([
        [finish],
      ]);
      await backend.resetSession(ConversationRef.chat(chatId));
      await send(
        backend,
        "again",
        history: [
          Message(
            id: "m1",
            role: MessageRole.user,
            createdAt: sentAt,
            parts: const [
              MessagePart.file(
                resource: "r1",
                filename: "diagram.png",
                mimeType: "image/png",
              ),
              MessagePart.text(text: "what is this?"),
            ],
          ),
        ],
      );

      expect(
        client.sent.first.map((m) => m.text).join(),
        contains("diagram.png"),
      );
    });

    test(
      "disposing a chat forgets it, and closes the shell that was running in it",
      () async {
        final backend = backendOver([
          [finish],
          [finish],
        ]);
        await send(backend, "first");
        await backend.disposeChat(chatId);
        await send(backend, "second");

        expect(
          client.sent.last.map((m) => m.text).join(),
          isNot(contains("first")),
        );
        expect(shell.closedSessions, [config.workspaceDir(chatId)]);
      },
    );

    test(
      "a turn holds its browser tab until it ends, even on a failure",
      () async {
        final browser = _RecordingBrowser();
        final backend = backendOver([
          [finish],
          [finish],
        ], browser: browser);
        await send(backend, "first");
        expect(browser.events, ["begin:$chatId", "end:$chatId"]);

        browser.events.clear();
        client.failures[1] = StateError("boom");
        await send(backend, "second");
        expect(browser.events, ["begin:$chatId", "end:$chatId"]);
        expect(browser.closed, isEmpty);
      },
    );

    test("disposing a chat closes its browser tab", () async {
      final browser = _RecordingBrowser();
      final backend = backendOver([
        [finish],
        [finish],
      ], browser: browser);
      await send(backend, "first");
      await backend.disposeChat(chatId);
      expect(browser.closed, [chatId]);
    });
  });

  group("the room's sessions", () {
    // The room's turns: Athena answering first, then a say addressed to
    // @explore with their reply. The reply's text is what its script said, and
    // its id comes off the text.
    Message sayFor(String text, List<String> addressees) => Message(
      id: "m-$text",
      role: MessageRole.user,
      createdAt: sentAt,
      parts: [MessagePart.text(text: text)],
      addressees: addressees,
    );
    Message replyBy(String text, {String author = "@athena"}) => Message(
      id: "m-$text",
      role: MessageRole.assistant,
      createdAt: sentAt,
      parts: [MessagePart.text(text: text)],
      author: author,
    );
    String transcript() => client.sent.last.map((m) => m.text).join("\n");

    test(
      "a warm session is synced with the room's history before a turn",
      () async {
        final backend = backendOver([
          [saidOnly("done one")],
          [saidOnly("done two")],
        ]);
        final m1 = sayFor("hello", const ["@athena"]);
        final r1 = replyBy("done one");
        await send(backend, "hello");
        expect(client.sent, hasLength(1));

        // What the room said since, neither an exchange this backend ran;
        // Athena's next dispatch words them into its session.
        final m2 = sayFor("explore the logs, @explore", const ["@explore"]);
        final r2 = replyBy("done two", author: "@explore");
        await send(
          backend,
          "thanks both",
          history: [m1, r1, m2, r2],
          participant: "athena",
        );

        expect(
          transcript(),
          contains(
            "Message from the user, addressed to "
            "@explore (not addressed to you):\n\nexplore the logs",
          ),
        );
        expect(transcript(), contains("Message from explore"));
        expect(transcript(), contains("thanks both"));
        // The say that opened the chat is dressed once; the later one never.
        expect(transcript(), contains("The user asks:\n\nhello"));
        expect(transcript(), isNot(contains("The user asks:\n\nthanks both")));
      },
    );

    test("a participant's session words what it already holds once", () async {
      // Three dispatches; the session's own last turn is in the next
      // dispatch's history too, and must not word twice.
      final backend = backendOver([
        [saidOnly("done one")],
        [saidOnly("done two")],
        [saidOnly("done three")],
      ]);
      final m1 = sayFor("hello", const ["@athena"]);
      final r1 = replyBy("done one");
      await send(backend, "hello");
      final m2 = sayFor("and how are you", const ["@athena"]);
      final r2 = replyBy("done two");
      await send(backend, "and how are you", history: [m1, r1]);
      await send(backend, "goodbye", history: [m1, r1, m2, r2]);

      final words = transcript();
      for (final text in [
        "hello",
        "done one",
        "and how are you",
        "done two",
        "goodbye",
      ]) {
        expect(words, contains(text));
      }
      // [system, system, m1, r1, m2, r2, and the say this turn answered].
      expect(client.sent.last, hasLength(7));
    });

    test("a member's first turn is filled from the room whole", () async {
      final backend = backendOver([
        [saidOnly("done one")],
        [saidOnly("done two")],
      ]);
      final m1 = sayFor("anyone home?", const ["@athena"]);
      final r1 = replyBy("done one");
      final m2 = sayFor("explore the logs, @explore", const ["@explore"]);
      final r2 = replyBy("done two", author: "@explore");
      await send(backend, "athena filler", history: [m1, r1]);

      // The member's own first dispatch fills from the room whole: the say
      // it was addressed with is its mail, verbatim and dressed.
      await send(
        backend,
        "warm-up filler",
        history: [m1, r1, m2, r2],
        participant: "explore",
      );
      expect(transcript(), contains("The user asks:\n\nexplore the logs"));
      // Athena's reply is her words, labeled; the say she answered rides in
      // the same wording.
      expect(transcript(), contains("Message from athena"));
      expect(transcript(), contains("addressed to @athena"));
    });

    test("a member's warm session catches up with the room's turns", () async {
      // One member turn, then the room's turns, then their say: the sync words
      // the room's turns on the covered end, in log order.
      final backend = backendOver([
        [saidOnly("done one")],
        [saidOnly("done two")],
        [saidOnly("done three")],
      ]);
      final m1 = sayFor("explore the logs, @explore", const ["@explore"]);
      final r1 = replyBy("done one", author: "@explore");
      await send(backend, "explore the logs, @explore");
      expect(client.sent, hasLength(1));

      final m2 = sayFor("anyone home?", const ["@athena"]);
      final r2 = replyBy("done two");
      final m3 = sayFor("room talk about the diff", const ["@reviewer"]);
      final r3 = replyBy("done three", author: "@reviewer");
      await send(backend, "room filler", history: [m1, r1, m2, r2]);

      // @explore's next dispatch syncs what the room said since.
      await send(
        backend,
        "carry on, @explore",
        history: [m1, r1, m2, r2, m3, r3],
        participant: "explore",
      );
      expect(transcript(), contains("room talk about the diff"));
      expect(transcript(), contains("Message from athena"));
      expect(transcript(), contains("Message from reviewer"));
      // And the turn's own prompt is the say, never worded twice.
      expect(transcript().split("carry on, @explore"), hasLength(2));
    });

    test(
      "a caller whose thread diverges from the log is not trusted",
      () async {
        // The next dispatch's history words something else in the covered ids'
        // place; the sync re-words from the log itself, never a caller's copy.
        final backend = backendOver([
          [saidOnly("done one")],
        ]);
        final m1 = sayFor("explore the logs, @explore", const ["@explore"]);
        final log = replyBy("what the log actually says", author: "@explore");
        await backend.store.saveState(makeState(chatId));
        await backend.store.append(chatId, recordsOf([m1, log]));

        await send(
          backend,
          "warm-up filler",
          history: [m1, log],
          participant: "explore",
        );

        final bogus = sayFor("somebody else's conversation", const ["@athena"]);
        final bogusReply = replyBy("the fake exchange");
        await send(
          backend,
          "carry on, @explore",
          history: [bogus, bogusReply, m1, log],
          participant: "explore",
        );

        expect(transcript(), contains("explore the logs"));
        expect(transcript(), contains("what the log actually says"));
        expect(transcript(), contains("carry on, @explore"));
        expect(transcript(), isNot(contains("somebody else's")));
        expect(transcript(), isNot(contains("the fake exchange")));
      },
    );

    test(
      "a warm session's live tail confirms across a tool-calling turn",
      () async {
        // The sync re-words the same records per message to confirm the tail,
        // and the two wordings must agree by content: matching on instance
        // identity would break the confirm and freeze the session's covered
        // ids.
        final backend = backendOver([
          [bashCall("grep logs", id: "c1")],
          [saidOnly("found ten hits")],
          [saidOnly("done two")],
          [saidOnly("done four")],
        ], respond: (_) => ok("hits\n"));

        final m1 = sayFor("grep the logs, @explore", const ["@explore"]);
        final live = Message(
          id: "m-live",
          role: MessageRole.assistant,
          createdAt: sentAt,
          parts: const [
            MessagePart.toolCall(
              toolCall: ToolCall(
                id: "c1",
                name: "bash",
                argumentsJson: '{"command":"grep logs"}',
              ),
              responseId: "r1",
            ),
            MessagePart.toolResult(
              result: ToolResult(callId: "c1", returnCode: 0, output: "hits\n"),
            ),
            MessagePart.text(text: "found ten hits", responseId: "r2"),
          ],
          author: "@explore",
        );
        await backend
            .sendPrompt(
              ConversationRef.chat(chatId),
              participant: "explore",
              m1,
              settings: const TurnSettings(
                model: "fake-model",
                provider: "fake",
                approveMode: ApproveMode.never,
              ),
            )
            .toList();

        // Athena's turn ran between, worded only into her session — never
        // this one's.
        final m2 = sayFor("anyone home?", const ["@athena"]);
        final r2 = replyBy("done two");
        await send(
          backend,
          "athena filler",
          history: [m1, live, m2, r2],
          participant: "athena",
        );

        // And @explore's next dispatch words Athena's exchange in; the prompt
        // below words nothing twice.
        await send(
          backend,
          "carry on, @explore",
          history: [m1, live, m2, r2],
          participant: "explore",
        );
        expect(transcript(), contains("anyone home?"));
        expect(transcript(), contains("Message from athena"));
        // The turn's own prompt is the say, never worded twice.
        expect(transcript().split("grep the logs"), hasLength(2));
      },
    );
  });

  group("asking one question", () {
    test("is one call, with the prompt as the whole of it", () async {
      final backend = backendOver([
        [saidOnly("Sorting a list of records")],
      ]);

      final answer = await backend.ask(
        "name this",
        model: "fake-model",
        provider: "fake",
      );

      expect(answer, "Sorting a list of records");
      expect(client.sent.single, hasLength(1));
      expect(client.sent.single.single.text, "name this");
    });

    test("an ask that fails answers nothing rather than failing", () async {
      final backend = backendOver([]);

      expect(await backend.ask("hi", model: "m", provider: "ghost"), isNull);
      client.failures[0] = const LlmException("no", statusCode: 500);
      expect(
        await backend.ask("hi", model: "fake-model", provider: "fake"),
        isNull,
      );
    });

    // The session is the conversation the agent holds; a question asked
    // outside it must not become part of it.
    test("the turn that follows has not heard of it", () async {
      final backend = backendOver([
        [saidOnly("An answer")],
        [finish],
      ]);
      await backend.ask(
        "name this chat",
        model: "fake-model",
        provider: "fake",
      );

      await send(backend, "hello there");

      expect(
        client.sent.last.map((m) => m.text).join(),
        isNot(contains("An answer")),
      );
      expect(
        client.sent.last.map((m) => m.text).join(),
        isNot(contains("name this chat")),
      );
    });
  });

  group("what the app asks it", () {
    test("the model list is whatever the providers offer", () async {
      final backend = backendOver([]);

      expect(await backend.models(), [
        const ModelOption(
          providerId: "fake",
          modelId: "fake-model",
          label: "fake · fake-model",
        ),
      ]);
    });

    // Neither program's models are in models.dev, so the window is what
    // the provider declares rather than the global 128k guess.
    test("a CLI provider's window is the one it declares", () {
      final backend = backendOver(
        [],
        endpoints: [
          ClaudeCliProvider(ClaudeCliProvider.preset.copyWith(id: "claude")),
          CodexCliProvider(CodexCliProvider.preset.copyWith(id: "codex")),
        ],
      );

      expect(
        backend.contextWindowOf((providerId: "claude", modelId: "opus")),
        200000,
      );
      expect(
        backend.contextWindowOf((providerId: "codex", modelId: "gpt-6-luna")),
        272000,
      );
      // The provider's default, where the chat names no model.
      expect(
        backend.contextWindowOf((providerId: "claude", modelId: null)),
        200000,
      );
    });

    test("shutting down closes the clients it opened", () async {
      final backend = backendOver([
        [finish],
      ]);
      await send(backend, "hi");
      await backend.shutdown();

      expect(client.closed, isTrue);
    });
  });

  group("compacting the conversation", () {
    Message said(int n, String text) => Message(
      id: "m$n",
      role: n.isEven ? MessageRole.user : MessageRole.assistant,
      createdAt: sentAt,
      parts: [MessagePart.text(text: text)],
    );

    const settings = TurnSettings(
      model: "fake-model",
      provider: "fake",
      approveMode: ApproveMode.never,
    );
    String textOf(List<LlmMessage> ask) => ask.map((m) => m.text).join("\n");

    /// A chat's room over [backend], and the repository it serves: the room is
    /// what writes the log a reload reads back.
    Future<(ChatRoom, ChatRepository)> roomOver(BuiltinBackend backend) async {
      final store = FileChatStore(config);
      await store.saveState(makeState(chatId));
      final repo = ChatRepository(
        store,
        backend,
        AppData(config),
        config,
        appSettings: (_) => AppSettings(
          defaultProviderId: "fake",
          defaultModelId: "fake-model",
          approveMode: ApproveMode.never,
        ),
        libraryFor: (_) => PromptLibrary([
          PromptDocument.parse(CompletionKind.agent, "athena", "You help."),
        ]),
      );
      final states = StreamController<ChatViewState>.broadcast(sync: true);
      final room = ChatRoom(
        ConversationRef.chat(chatId),
        repo,
        _ChatHost(repo, states),
      );
      addTearDown(() async {
        await room.abort();
        room.dispose();
        await states.close();
      });
      return (room, repo);
    }

    test("a model whose own window is past Total Context is not compacted on "
        "its reply ceiling", () async {
      providers = const [];
      final backend = backendOver(
        [
          [
            LlmCompletion(
              message: LlmMessage(
                role: LlmRole.assistant,
                toolCalls: [
                  LlmToolCall(
                    id: "c1",
                    name: "bash",
                    argumentsJson: '{"command":"true"}',
                  ),
                ],
              ),
              usage: const LlmUsage(inputTokens: 250000, outputTokens: 10),
            ),
          ],
          [finish],
        ],
        endpoints: [
          _BigModelProvider(
            const LlmProviderConfig(
              id: "fake",
              api: LlmApi.openai,
              baseUrl: "https://example.test/v1",
              defaultModelId: "fake-model",
            ),
            (_, _) => client,
          ),
        ],
        respond: (_) => ok(""),
      );

      final events = await send(backend, "run it");

      // 250010 is under the 360k mark of a 400k Total Context, and the
      // model's own million-token window leaves room for its 384k reply.
      expect(events.whereType<CompactionEvent>(), isEmpty);
      expect(events.whereType<DoneEvent>(), hasLength(1));
      expect(client.sent, hasLength(2));
    });

    test("a tail too big for one ask is read in pieces, each folded into "
        "the next", () async {
      // A window the model's catalog does not know is the settings' guess,
      // small enough here that the two big messages cannot share an ask.
      await SettingsRepo(AppData(config)).write(
        SettingKeys.totalContext,
        8192,
        SettingAddress.app(SettingsOrigin.here),
      );
      final backend = backendOver([
        [saidOnly("<summary>the first half</summary>")],
        [saidOnly("<summary>all of it</summary>")],
      ]);
      final history = [
        for (var n = 0; n < 10; n++) said(n, "early $n"),
        said(10, "a" * 10000),
        said(11, "b" * 10000),
        said(12, "keep this"),
        said(13, "kept"),
      ];

      final outcome = await backend.compact(
        ConversationRef.chat(chatId),
        viewer: "athena",
        history: history,
        compactions: const [
          ConversationCompaction(upToMessageId: "m9", summary: "earlier work"),
        ],
        settings: settings,
        instructions: null,
      );

      final marker = (outcome as Compacted).marker;
      expect(marker.summary, "all of it");
      expect(marker.upToMessageId, "m13");
      final [first, second] = client.sent;
      expect(textOf(first), contains("a" * 100));
      // The marker's summary once: the conversation's own summary turn
      // carries it, not the request beside it.
      expect("earlier work".allMatches(textOf(first)), hasLength(1));
      expect(textOf(first), isNot(contains("b" * 100)));
      // The second piece opens with the first piece's summary, worded as the
      // conversation's own summary turn.
      expect(second.first.role, LlmRole.user);
      expect(
        second.first.text,
        contains("<summary>\nthe first half\n</summary>"),
      );
      expect("the first half".allMatches(textOf(second)), hasLength(1));
      expect(textOf(second), contains("b" * 100));
      expect(textOf(second), contains("keep this"));
      expect(textOf(second), contains("the first half"));
      expect(textOf(second), isNot(contains("a" * 100)));
    });

    test("a step too big for an ask alone keeps its ends and says what was "
        "cut", () async {
      await SettingsRepo(AppData(config)).write(
        SettingKeys.totalContext,
        8192,
        SettingAddress.app(SettingsOrigin.here),
      );
      final backend = backendOver([
        [saidOnly("<summary>greeted</summary>")],
        [saidOnly("<summary>done</summary>")],
      ]);

      final outcome = await backend.compact(
        ConversationRef.chat(chatId),
        viewer: "athena",
        history: [said(0, "hi"), said(1, "start${"x" * 40000}end")],
        compactions: const [],
        settings: settings,
        instructions: null,
      );

      expect((outcome as Compacted).marker.upToMessageId, "m1");
      // A piece of its own, the step before it already asked.
      final [_, last] = client.sent;
      final asked = textOf(last);
      expect(asked, contains("startxxx"));
      expect(asked, contains("xxxend"));
      expect(asked, contains("characters were cut from the middle here"));
    });

    test("a piece the summarizer will not answer is asked again, and "
        "nothing is recorded when it still does not", () async {
      final backend = backendOver([
        [saidOnly("")],
        [saidOnly("")],
      ]);

      final outcome = await backend.compact(
        ConversationRef.chat(chatId),
        viewer: "athena",
        history: [said(0, "hi"), said(1, "hello")],
        compactions: const [],
        settings: settings,
        instructions: null,
      );

      expect(
        (outcome as NotCompacted).reason,
        "The summarizer gave back an empty summary.",
      );
      final [first, second] = client.sent;
      expect(textOf(second), textOf(first));
    });

    test("a turn that crosses the share compacts and goes on, and a reload "
        "words the same summary", () async {
      final backend = backendOver([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "c1",
                  name: "bash",
                  argumentsJson: '{"command":"true"}',
                ),
              ],
            ),
            usage: const LlmUsage(inputTokens: 370000, outputTokens: 10),
          ),
        ],
        [
          saidOnly(
            "<summary>The user asked to run true, and it ran.</summary>",
          ),
        ],
        [finish],
        [finish],
      ], respond: (_) => ok(""));
      final (room, repo) = await roomOver(backend);

      await room.send("run it");
      await room.turnDone;

      final chat = room.state.chat!;
      final marker = chat.compactions.single;
      // The call and its result are what the summary replaced.
      expect(marker.upToMessageId, chat.messages.last.id);
      expect(marker.coveredParts, 2);
      // 0: the tool call, 1: the summarizer's ask, 2: the request the summary
      // went out on. The user's own message is kept word for word above it.
      final continued = client.sent[2];
      final kept = continued[continued.length - 2];
      expect(
        continued.where((m) => m.role != LlmRole.system).map((m) => m.role),
        [LlmRole.user, LlmRole.user],
      );
      expect(kept.text, contains("run it"));
      expect(continued.last.text, contains("The user asked to run true"));

      // A reload builds the kept message, the summary the live turn read,
      // then what the reply said after the cut.
      final reopened = await repo.openChat(chatId);
      expect(reopened.compactions.single.coveredParts, 2);
      final projected = await projectionOf(
        reopened.messages,
        viewer: "athena",
        load: noResources,
        compactions: reopened.compactions,
        userTailTokens: AppSettings.defaultUserTailTokens,
      );
      expect(projected.map((m) => m.text), [
        kept.text,
        continued.last.text,
        "done",
      ]);

      // The next turn on the same backend runs over the warm session, synced
      // from the log: the same kept message and summary, then what the reply
      // said after it.
      await room.send("again");
      await room.turnDone;
      final next = client.sent.last;
      expect(
        next.map((m) => (m.role, m.text)),
        containsAllInOrder([
          (LlmRole.user, kept.text),
          (LlmRole.user, continued.last.text),
          (LlmRole.assistant, "done"),
        ]),
      );
    });

    test("a compacted turn that says nothing after the cut does not send the "
        "reply again", () async {
      final backend = backendOver([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "c1",
                  name: "bash",
                  argumentsJson: '{"command":"true"}',
                ),
              ],
            ),
            usage: const LlmUsage(inputTokens: 370000, outputTokens: 10),
          ),
        ],
        [
          saidOnly(
            "<summary>The user asked to run true, and it ran.</summary>",
          ),
        ],
        [saidOnly("", stop: LlmStop.refused)],
        [finish],
      ], respond: (_) => ok(""));
      final (room, _) = await roomOver(backend);

      await room.send("run it");
      await room.turnDone;
      expect(room.state.chat!.compactions.single.coveredParts, 2);
      final continued = client.sent[2];
      final kept = continued[continued.length - 2];
      expect(continued.last.text, contains("The user asked to run true"));

      // Nothing was said after the cut, so the warm session holds no tail:
      // the next turn sends the kept message and the summary, and none of
      // what they replaced.
      await room.send("again");
      await room.turnDone;
      final next = client.sent.last;
      expect(
        next.where((m) => m.role == LlmRole.user).map((m) => m.text),
        containsAllInOrder([kept.text, continued.last.text, contains("again")]),
      );
      expect(next.any((m) => m.role == LlmRole.tool), isFalse);
    });
  });

  /// Auto-memory on over the default store; [bg] adds the background model
  /// pair, [extract] is the sub-gate.
  MemorySettings memory({bool extract = true, bool bg = true}) =>
      MemorySettings(
        autoMemory: true,
        extract: extract,
        memoryDir: config.memoryDir(),
        bgModel: bg ? "fake-model" : null,
        bgProvider: bg ? "fake" : null,
      );

  group("writing memories after a turn", () {
    late MemoryStore store;

    setUp(
      () => store = MemoryStore(const LocalFileSystem(), config.memoryDir()),
    );

    test(
      "a finished turn leaves the memory the background model kept",
      () async {
        // The first scripted turn is the agent finishing; the second is the
        // extraction call answering with the one fact it kept.
        final backend = backendOver([
          [finish],
          [saidOnly('{"memories": ["the user likes tabs over spaces"]}')],
        ]);

        await send(backend, "how should I indent this", memory: memory());

        await untilMemory(store, "the user likes tabs over spaces");
        final entry = (await store.entries()).single;
        expect(entry.chat, chatId);
      },
    );

    test("an extraction that names nothing writes nothing", () async {
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
      ]);

      await send(backend, "how should I indent this", memory: memory());

      await waitFor(() => client.sent.length == 2, what: "the extraction");
      await pumpEvents();
      expect(await store.entries(), isEmpty);
    });

    test(
      "the extraction is asked the exchange and what is already kept",
      () async {
        final existing = await store.add("the user likes tabs over spaces");
        final backend = backendOver([
          [saidOnly("use spaces, the user changed their mind")],
          [saidOnly('{"memories": []}')],
        ]);

        await send(backend, "how should I indent this", memory: memory());

        // The extraction is unwatched background work: polled, not beaten.
        await waitFor(
          () => client.sent.length >= 2,
          what: "the extraction call",
        );

        final question = client.sent.last.last;
        expect(question.text, contains("how should I indent this"));
        expect(
          question.text,
          contains("use spaces, the user changed their mind"),
        );
        // The kept memory, with the id the replacement ops take.
        expect(question.text, contains("the user likes tabs over spaces"));
        expect(question.text, contains(existing.id));
        expect(question.text, contains("JSON"));
      },
    );

    test("a replacement corrects the kept memory in place", () async {
      final existing = await store.add("the user likes tabs over spaces");
      final backend = backendOver([
        [saidOnly("use spaces, the user changed their mind")],
        [
          saidOnly(
            jsonEncode({
              "memories": <String>[],
              "replaces": {existing.id: "the user likes spaces over tabs"},
            }),
          ),
        ],
      ]);

      await send(backend, "how should I indent this", memory: memory());

      await untilMemory(store, "the user likes spaces over tabs");
      final entries = await store.entries();
      expect(entries, hasLength(1));
      expect(entries.single.id, existing.id);
      expect(entries.single.text, "the user likes spaces over tabs");
      expect(entries.single.chat, chatId);
    });

    test("a delete spends the kept memory", () async {
      final existing = await store.add("a fact that turned out wrong");
      final backend = backendOver([
        [saidOnly("never mind that, it was wrong")],
        [
          saidOnly(
            jsonEncode({
              "memories": <String>[],
              "delete": [existing.id],
            }),
          ),
        ],
      ]);

      await send(backend, "let me correct the record", memory: memory());

      await waitFor(
        () async => (await store.entries()).isEmpty,
        what: "the drop",
      );
    });

    test("kept facts land as a note the page can see", () async {
      final backend = backendOver([
        [saidOnly("the user likes tabs over spaces")],
        [
          saidOnly(
            '{"memories": ["the user likes tabs over spaces", "the user is on the west coast"]}',
          ),
        ],
      ]);
      final notes = <MemoryNote>[];
      final subscription = backend.memoryNotes.listen(notes.add);

      await send(backend, "a little about me", memory: memory());

      await waitFor(() => notes.isNotEmpty, what: "the note");
      await subscription.cancel();
      expect(notes.single.chatId, chatId);
      expect(notes.single.kept, 2);
    });

    test("no note where nothing new was kept", () async {
      final existing = await store.add("the user likes tabs over spaces");
      final backend = backendOver([
        [saidOnly("still tabs, by the way")],
        [
          saidOnly(
            jsonEncode({
              "memories": <String>[],
              "replaces": {existing.id: "the user likes tabs over spaces"},
            }),
          ),
        ],
      ]);
      final notes = <MemoryNote>[];
      final subscription = backend.memoryNotes.listen(notes.add);

      await send(backend, "how should I indent this", memory: memory());
      await waitFor(() => client.sent.length == 2, what: "the extraction");
      await pumpEvents();
      await subscription.cancel();

      expect(notes, isEmpty);
      expect(
        (await store.entries()).single.text,
        "the user likes tabs over spaces",
      );
    });

    test("no background model, nothing is written", () async {
      final backend = backendOver([
        [finish],
      ]);

      await send(
        backend,
        "how should I indent this",
        memory: memory(bg: false),
      );

      await pumpEvents();
      expect(await store.entries(), isEmpty);
    });

    test("the extract gate off, nothing is written", () async {
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": ["a fact"]}')],
      ]);

      await send(
        backend,
        "how should I indent this",
        memory: memory(extract: false),
      );

      await pumpEvents();
      expect(await store.entries(), isEmpty);
    });

    test("an aborted turn writes nothing", () async {
      final backend = backendOver([
        [bashCall("touch marker")],
        [saidOnly('{"memories": ["a fact"]}')],
      ]);
      final events = <AgentEvent>[];
      final turn = backend
          .sendPrompt(
            ConversationRef.chat(chatId),
            participant: "athena",
            userMessage("hi", at: sentAt),
            settings: TurnSettings(
              model: "fake-model",
              provider: "fake",
              approveMode: ApproveMode.ask,
              memory: memory(),
            ),
          )
          .listen(events.add);
      await untilPending(
        "the approval",
        () => backend.pendingApprovals(chatId),
      );

      await backend.abort(ConversationRef.chat(chatId));
      await turn.cancel();
      await pumpEvents();

      expect(events.whereType<DoneEvent>().single.aborted, isTrue);
      expect(await store.entries(), isEmpty);
    });
  });

  group("tidying the memories in the background", () {
    late MemoryStore store;

    setUp(
      () => store = MemoryStore(const LocalFileSystem(), config.memoryDir()),
    );

    Future<List<MemoryEntry>> seed(int n) async => [
      for (var i = 0; i < n; i++) await store.add("the user likes thing $i"),
    ];

    /// The consolidation's own question, out of what the client was sent.
    String tidyQuestion() {
      for (final call in client.sent) {
        final asked = [
          for (final m in call) m.text,
        ].where((t) => t.contains("Tidy")).toList();
        if (asked.length == 1) return asked.single;
      }
      fail("the consolidation was never asked");
    }

    /// The pass's stamp is what says it is done: whatever it wrote is in by
    /// the time it leaves one.
    Future<void> untilStamped() async {
      await waitFor(
        () async => await store.lastConsolidated() != null,
        what: "the stamp",
      );
    }

    test("a store that has not grown is never asked to be tidied", () async {
      await seed(3);
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
      ]);

      await send(backend, "hello again", memory: memory());

      // The extraction is the second call; a tidy would be a third after it.
      await waitFor(() => client.sent.length >= 2, what: "the extraction");
      await pumpEvents();
      expect(client.sent, hasLength(2));
      expect(await store.lastConsolidated(), isNull);
    });

    test("a grown store is merged and pruned behind the turn", () async {
      final entries = await seed(consolidationMinEntries);
      final keep = entries.first;
      final spend = entries[1];
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
        [
          saidOnly(
            jsonEncode({
              "memories": <String>[],
              "replaces": {keep.id: "the user likes things one and two"},
              "delete": [spend.id],
            }),
          ),
        ],
      ]);

      await send(backend, "hello again", memory: memory());

      await untilMemory(store, "the user likes things one and two");
      await untilStamped();
      final texts = [for (final e in await store.entries()) e.text];
      expect(texts, isNot(contains("the user likes thing 1")));
      expect(texts, hasLength(consolidationMinEntries - 1));
      // The pass was asked the whole store.
      final question = tidyQuestion();
      expect(question, contains(entries.last.id));
      expect(question, contains(keep.id));
    });

    test("a tidied store is not asked again inside the interval", () async {
      await seed(consolidationMinEntries);
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
        [saidOnly('{"memories": [], "replaces": {}, "delete": []}')],
        // The second turn: the agent and its extraction, and nothing after.
        [finish],
        [saidOnly('{"memories": []}')],
      ]);

      await send(backend, "one", memory: memory());
      await untilStamped();

      await send(backend, "two", memory: memory());
      await waitFor(() => client.sent.length >= 5, what: "the extraction");
      await pumpEvents();

      expect(client.sent, hasLength(5));
    });

    test("a pass that finds nothing still stamps its hour", () async {
      await seed(consolidationMinEntries);
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
        [saidOnly('{"memories": [], "replaces": {}, "delete": []}')],
      ]);

      await send(backend, "hello again", memory: memory());
      await untilStamped();

      expect((await store.entries()).length, consolidationMinEntries);
    });

    test("pinned memories are neither offered nor spent", () async {
      // One over the threshold: the pinned entry is not offered, so it is
      // not counted either.
      final entries = await seed(consolidationMinEntries + 1);
      final pinnedEntry = entries.first;
      final spend = entries[1];
      await store.pin(pinnedEntry.id);
      final backend = backendOver([
        [finish],
        [saidOnly('{"memories": []}')],
        [
          saidOnly(
            jsonEncode({
              "memories": <String>[],
              "delete": [pinnedEntry.id, spend.id],
            }),
          ),
        ],
      ]);

      await send(backend, "hello again", memory: memory());

      await waitFor(
        () async => !(await store.entries()).any((e) => e.id == spend.id),
        what: "the spending",
      );
      final remaining = await store.entries();
      expect(
        remaining.where((e) => e.id == pinnedEntry.id).single.pinned,
        isTrue,
      );
      expect(tidyQuestion(), isNot(contains(pinnedEntry.id)));
    });
  });

  group("the turn's rules reach the agent", () {
    test("a deny rule refuses the command before the mode", () async {
      final backend = backendOver([
        [bashCall("rm -rf /tmp/entoli-probe")],
        [saidOnly("done")],
      ], respond: (command) => ok("ran"));
      final events = await send(
        backend,
        "run rm -rf /tmp/entoli-probe",
        approveMode: ApproveMode.ask,
        permissions: const [
          PermissionRule(
            tool: "bash",
            pattern: "rm *",
            decision: PermissionDecision.deny,
          ),
        ],
      );
      expect(shell.ran, isEmpty, reason: "a deny rule refuses without running");
      final text = events
          .whereType<ToolResultEvent>()
          .map((r) => [r.result.output, r.result.exceptionInfo ?? ""].join(" "))
          .join();
      expect(text, contains("permission rule"));
    });
  });
}

/// Let the turn get as far as it can before the test looks: the prompt lays
/// down the chat's directories before the agent starts.
Future<void> pumpEvents() => TrackedDisk.atRest();

/// [read]'s first answer that holds anything: a question or an approval, for
/// the test to act on once it is on screen.
Future<List> untilPending(String what, FutureOr<List> Function() read) async {
  var pending = const [];
  await waitFor(
    () async => (pending = await read()).isNotEmpty,
    what: "$what pending",
  );
  return pending;
}

/// Extraction runs unwatched, so a test polls the store until [want] is in it
/// rather than awaiting the turn, which is over the moment the extraction
/// starts.
Future<void> untilMemory(MemoryStore store, String want) => waitFor(
  () async => (await store.entries()).any((e) => e.text == want),
  what: "the memory '$want'",
);

/// [inner]'s first answer, held until [gate] completes: a classifier still
/// thinking.
class _Held implements LlmClient {
  _Held(this.inner, this.gate);

  final FakeLlmClient inner;
  final Future<void> gate;

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    final chunks = await inner
        .stream(messages, model: model, tools: tools)
        .toList();
    if (inner.sent.length == 1) await gate;
    yield* Stream.fromIterable(chunks);
  }

  @override
  void close() {}
}

/// A browser that records when a turn holds its tab and when a chat's tab is
/// closed.
class _RecordingBrowser implements AgentBrowser {
  final events = <String>[];
  final closed = <String>[];

  @override
  bool get available => true;

  @override
  bool get configured => true;

  @override
  bool get inApp => false;

  @override
  bool get trustedInput => true;

  @override
  ValueListenable<bool> get running => ValueNotifier(false);

  @override
  ValueListenable<Set<String>> get openTabs => ValueNotifier(const {});

  @override
  BrowserTab tab(String chatId) => _RecordingTab();

  @override
  void beginTurn(String chatId) => events.add("begin:$chatId");

  @override
  void endTurn(String chatId) => events.add("end:$chatId");

  @override
  Future<void> closeTab(String chatId) async {
    closed.add(chatId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingTab implements BrowserTab {
  @override
  String? downloadDir;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A chat's room with nobody watching: the room is what writes the log, so a
/// test that wants the marker a turn leaves on it runs the turn through one.
class _ChatHost implements RoomHost {
  _ChatHost(this._repo, this._states);

  final ChatRepository _repo;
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
  ChatSubAgents get subAgents => const NoSubAgents();

  @override
  void report(ConversationRef to, BackgroundReport report) {}
}

/// A provider whose model is in the catalog's world: a million-token window
/// and a 384k reply, as the big hosted models have.
class _BigModelProvider extends FakeProvider {
  _BigModelProvider(super.config, super.build);

  @override
  ModelInfo? modelInfo(String? modelId) =>
      ModelInfo(id: modelId ?? "fake-model", context: 1048576, output: 384000);
}
