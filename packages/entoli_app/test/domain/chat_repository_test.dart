import "dart:async";
import "dart:convert";
import "dart:io";

import "package:fake_async/fake_async.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/conversation_ref.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/agent_backend.dart" show TurnSettings;
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_card_states.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/builtin_project.dart"
    show AgentCapability, myTeamNote;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/project_folder.dart";
import "package:entoli_core/model/shell.dart" show UnavailableShell;
import "package:entoli_shell/host_project_folders.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_app/providers.dart"
    show appDataProvider, appSettingsProvider;

import "../fakes.dart";
import "../harness.dart";
import "../tracked_disk.dart";

void main() {
  late Directory tmp;
  late FakeBackend backend;

  late AppConfig config;

  ChatRepository repoWith(
    AppSettings settings, {
    PromptLibrary? library,
    ProjectFolders projectFolders = const ProjectFolders.none(),
    bool Function(ModelChoice pick)? modelHere,
    FileChatStore? store,
  }) {
    return ChatRepository(
      store ?? FileChatStore(config),
      backend,
      withAppSettings(AppData(config), settings),
      libraryFor: library == null ? null : (_) => library,
      projectFolders: (_) => projectFolders,
      modelHere: modelHere ?? (_) => true,
    );
  }

  /// An agent whose file names [choice] as its preferred LLM.
  PromptDocument agentWithPreferred(String name, ModelChoice choice) =>
      AgentDefinition.of(
        PromptDocument.parse(
          CompletionKind.agent,
          name,
          "---\ndescription: d\n---\n\nBody.",
        ),
      ).withPreferredLlm(choice).document!;

  /// A repo whose chat default is Anthropic and whose custom agent
  /// `researcher` prefers `ollama-cloud/qwen-2.5`.
  ChatRepository researcherRepo({bool Function(ModelChoice pick)? modelHere}) =>
      repoWith(
        AppSettings(
          defaultProviderId: "anthropic",
          defaultModelId: "claude-sonnet-4",
        ),
        library: PromptLibrary([
          agentWithPreferred("researcher", (
            providerId: "ollama-cloud",
            modelId: "qwen-2.5",
          )),
        ]),
        modelHere: modelHere,
      );

  /// A chat that is on disk, the way one is by the time a prompt is sent.
  Future<Chat> savedChat(ChatRepository repo) async {
    final chat = await repo.createChat();
    await writeChatVia(repo, chat);
    return chat;
  }

  /// What the chat settings page would have written.
  Future<void> pinChatModel(
    String chatId, {
    String? provider,
    String? model,
  }) async {
    Directory(config.chatDir(chatId)).createSync(recursive: true);
    await settingsIn(config).writeAll(
      ChatMeta(provider: provider, model: model).doc,
      SettingAddress.chat(SettingsOrigin.here, chatId),
    );
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("chat_repo_test_");
    config = AppConfig.forDirectory(const LocalFileSystem(), tmp.path);
    Directory(config.chatsDir()).createSync(recursive: true);
    backend = FakeBackend();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test("a chat without its own model runs on the app default", () async {
    final repo = repoWith(
      AppSettings(
        defaultProviderId: "anthropic",
        defaultModelId: "claude-sonnet-4",
      ),
    );
    final chat = await repo.createChat();

    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("hi"),
        )
        .toList();

    expect(backend.prompts.single.settings.provider, "anthropic");
    expect(backend.prompts.single.settings.model, "claude-sonnet-4");
  });

  test("a chat's own model wins over the app default", () async {
    final repo = repoWith(
      AppSettings(
        defaultProviderId: "anthropic",
        defaultModelId: "claude-sonnet-4",
      ),
    );
    final chat = await savedChat(repo);

    await pinChatModel(
      chat.state.id,
      provider: "ollama-cloud",
      model: "qwen-2.5",
    );

    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("hi"),
        )
        .toList();

    expect(backend.prompts.single.settings.provider, "ollama-cloud");
    expect(backend.prompts.single.settings.model, "qwen-2.5");
  });

  test("an agent's preferred LLM wins over the chat's model", () async {
    final repo = researcherRepo();
    final chat = await savedChat(repo);
    await pinChatModel(
      chat.state.id,
      provider: "anthropic",
      model: "claude-sonnet-4",
    );

    await repo
        .sendPrompt(
          participant: "researcher",
          ConversationRef.chat(chat.state.id),
          userMessage("hi"),
        )
        .toList();

    expect(backend.prompts.single.settings.provider, "ollama-cloud");
    expect(backend.prompts.single.settings.model, "qwen-2.5");
  });

  test(
    "a preferred LLM that is not available falls back to the chat's model",
    () async {
      final repo = researcherRepo(
        modelHere: (pick) => pick.providerId != "ollama-cloud",
      );
      final chat = await savedChat(repo);

      await repo
          .sendPrompt(
            participant: "researcher",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.provider, "anthropic");
      expect(backend.prompts.single.settings.model, "claude-sonnet-4");
    },
  );

  test(
    "an agent's preferred LLM sets the window its turns are measured against",
    () async {
      final repo = researcherRepo();
      final chat = await savedChat(repo);
      backend.windowHolder["claude-sonnet-4"] = 200000;
      backend.windowHolder["qwen-2.5"] = 32000;

      expect(await repo.contextWindowOf(chat.state.id), 200000);
      expect(
        await repo.contextWindowOf(chat.state.id, participant: "researcher"),
        32000,
      );

      final unavailable = researcherRepo(
        modelHere: (pick) => pick.providerId == "anthropic",
      );
      expect(
        await unavailable.contextWindowOf(
          chat.state.id,
          participant: "researcher",
        ),
        200000,
      );
    },
  );

  test("compaction runs on the room's preferred LLM", () async {
    final repo = researcherRepo();
    final chat = await savedChat(repo);

    await repo.compact(
      ConversationRef.chat(chat.state.id),
      history: const [],
      compactions: const [],
      instructions: null,
      viewer: "researcher",
    );

    expect(backend.compactionCalls.single.settings.provider, "ollama-cloud");
    expect(backend.compactionCalls.single.settings.model, "qwen-2.5");
  });

  test("a chat's own Thinking wins over the app's", () async {
    final repo = repoWith(AppSettings(reasoningEffort: ReasoningEffort.low));
    final chat = await savedChat(repo);
    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("hi"),
        )
        .toList();
    expect(backend.prompts.last.settings.reasoningEffort, ReasoningEffort.low);

    await settingsIn(config).writeAll(
      ChatMeta(reasoningEffort: ReasoningEffort.high).doc,
      SettingAddress.chat(SettingsOrigin.here, chat.state.id),
    );
    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("again"),
        )
        .toList();
    expect(backend.prompts.last.settings.reasoningEffort, ReasoningEffort.high);
  });

  test(
    "a chat's model is never paired with the app default's provider",
    () async {
      final repo = repoWith(
        AppSettings(
          defaultProviderId: "anthropic",
          defaultModelId: "claude-sonnet-4",
        ),
      );
      final chat = await savedChat(repo);

      await pinChatModel(chat.state.id, model: "qwen-2.5");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.model, "qwen-2.5");
      expect(backend.prompts.single.settings.provider, isNull);
    },
  );

  // A carried-on turn resolves settings as the chat is set now, not as when it
  // was cut off.
  test(
    "carrying a turn on resolves the same settings a prompt would",
    () async {
      final repo = repoWith(
        AppSettings(
          defaultProviderId: "anthropic",
          defaultModelId: "claude-sonnet-4",
        ),
      );
      final chat = await savedChat(repo);

      await pinChatModel(
        chat.state.id,
        provider: "ollama-cloud",
        model: "qwen-2.5",
      );

      await repo
          .resumeTurn(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
          )
          .toList();

      expect(backend.resumes.single.settings.provider, "ollama-cloud");
      expect(backend.resumes.single.settings.model, "qwen-2.5");
    },
  );

  group("creating one", () {
    test("writes it, and lists it, straight away", () async {
      final repo = repoWith(AppSettings());
      final chat = await repo.createChat();

      expect(File(config.stateFile(chat.state.id)).existsSync(), isTrue);
      expect((await repo.listChats()).single.id, chat.state.id);
      expect((await repo.openChat(chat.state.id)).state.id, chat.state.id);
    });

    // What the caller decided before there was a chat to hang it on: the
    // reminder pinning `approveMode`, and the new-chat screen's settings page.
    test("the settings it is handed land with it", () async {
      final repo = repoWith(AppSettings());

      final chat = await repo.createChat(
        meta: ChatMeta(provider: "ollama-cloud", model: "qwen-2.5"),
      );

      expect((await repo.loadMeta(chat.state.id)).model, "qwen-2.5");
      expect(metaOnDisk(config, chat.state.id).model, "qwen-2.5");
    });

    // Written before the meta, or the store files the meta under the default
    // project whatever the chat says.
    test("one made in a project is written under it", () async {
      final repo = repoWith(AppSettings());

      final chat = await repo.createChat(
        project: "work",
        meta: ChatMeta(model: "qwen-2.5"),
      );

      expect(
        File(config.stateFile(chat.state.id, project: "work")).existsSync(),
        isTrue,
      );
      expect(
        File(config.metaFile(chat.state.id, project: "work")).existsSync(),
        isTrue,
      );
      expect((await repo.listChats()).single.project, "work");
    });
  });

  group("projects", () {
    test("the turn is told which project's files it works in", () async {
      final repo = repoWith(AppSettings(defaultProviderId: "anthropic"));
      final chat = await repo.createChat(project: "work");
      await writeChatVia(repo, chat);

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.project, "work");
    });

    test("deleting a project drops the sessions of the chats in it", () async {
      final repo = repoWith(AppSettings());
      final kept = await repo.createChat();
      await writeChatVia(repo, kept);
      final gone = await repo.createChat(project: "work");
      await writeChatVia(repo, gone);

      await repo.deleteProject("work");

      expect((await repo.listChats()).single.id, kept.state.id);
      expect(backend.disposed, [gone.state.id]);
    });

    test("a moved chat's next turn runs in its new project", () async {
      final repo = repoWith(AppSettings(defaultProviderId: "anthropic"));
      final chat = await repo.createChat();
      await writeChatVia(repo, chat);

      await repo.moveChat(chat.state.id, "work");
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.project, "work");
    });

    // A built-in project is shipped, not user-made: its name cannot be created
    // or deleted, and a turn resolves against its spec.
    test("a built-in project's name cannot be created or deleted", () async {
      final repo = repoWith(AppSettings());

      // `createProject` throws before it returns a future; `deleteProject` is
      // async, so its refusal is a future error.
      expect(() => repo.createProject("anonymous"), throwsArgumentError);
      await expectLater(repo.deleteProject("anonymous"), throwsArgumentError);
      expect(() => repo.createProject("my-team"), throwsArgumentError);
      await expectLater(repo.deleteProject("my-team"), throwsArgumentError);
    });

    /// A seeded turn in [project]; the settings the turn resolved.
    turnSettings(String? project) async {
      final repo = repoWith(
        AppSettings(profile: const Profile(name: "Tea Fan"), autoMemory: true),
      );
      final chat = await repo.createChat(project: project);
      await writeChatVia(repo, chat);
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();
      return backend.prompts.last.settings;
    }

    test("a turn in an offline copy is told it is one", () async {
      final copy = await turnSettings(
        const OfflineProject("device", "work").name,
      );
      expect(copy.bundledInstructions, offlineCopyNote);
      expect(copy.includesUserInstructions, isTrue);
      expect(copy.disabled, {AgentCapability.trigger});
    });

    test("what a turn carries comes from the project's spec", () async {
      // My Team inherits the app's profile and memory, unlike Anonymous,
      // and shares the workspace.
      final team = await turnSettings("my-team");
      expect(team.project, "my-team");
      expect(team.profile, isNotNull);
      expect(team.memory.autoMemory, isTrue);
      expect(team.sharedWorkspace, isTrue);
      expect(team.disabled, isEmpty);
      // It ships the room's note, and reads the user's instruction files on
      // top of it.
      expect(team.bundledInstructions, myTeamNote);
      expect(team.includesUserInstructions, isTrue);

      // Anonymous: the app's profile is set, but the built-in says none.
      final anon = await turnSettings("anonymous");
      expect(anon.project, "anonymous");
      expect(anon.profile, isNull);
      expect(anon.memory.autoMemory, isFalse);
      expect(anon.sharedWorkspace, isFalse);
      // A watched turn takes away only the built-in's integrations and MCP
      // servers.
      expect(anon.disabled, {
        AgentCapability.integrations,
        AgentCapability.mcp,
      });
      // The built-in ships its own note; the user's files are not read.
      expect(anon.bundledInstructions, contains("anonymous chat"));
      expect(anon.includesUserInstructions, isFalse);

      // The default project keeps the app's profile and memory, and reads
      // its files; nothing ships in their place.
      final def = await turnSettings(null);
      expect(def.project, isNull);
      expect(def.profile, isNotNull);
      expect(def.memory.autoMemory, isTrue);
      expect(def.sharedWorkspace, isTrue);
      expect(def.bundledInstructions, isNull);
      expect(def.includesUserInstructions, isFalse);
    });

    test(
      "a turn's policy names the classifier the settings name now",
      () async {
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();
        final policy = backend.prompts.last.settings.policy;
        expect((await policy()).classifier, (providerId: null, modelId: null));

        await seedHere(config, {
          SettingKeys.classifierProviderId: "judge",
          SettingKeys.classifierModelId: "judge-model",
        });

        expect((await policy()).classifier, (
          providerId: "judge",
          modelId: "judge-model",
        ));
      },
    );

    test(
      "Landlock: the project's answer over the app's, unset is on",
      () async {
        expect(
          (await (await turnSettings("my-team")).policy()).sandboxed,
          isTrue,
        );
        await config.documents.write(
          config.projectSettingsFile(),
          '{"sandbox": false}',
        );
        expect(
          (await (await turnSettings("my-team")).policy()).sandboxed,
          isFalse,
        );
        await config.documents.write(
          config.projectSettingsFile(project: "my-team"),
          '{"sandbox": true}',
        );
        expect(
          (await (await turnSettings("my-team")).policy()).sandboxed,
          isTrue,
        );
      },
    );

    test(
      "an Omada-on project runs the room note and keeps the task tool",
      () async {
        await repoWith(AppSettings()).createProject("team");
        // What the project settings page writes when Omada is flipped on.
        await config.documents.write(
          config.projectSettingsFile(project: "team"),
          '{"omada": true}',
        );
        final repo = repoWith(AppSettings());
        final on = await repo.createChat(project: "team");
        await writeChatVia(repo, on);
        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(on.state.id),
              userMessage("hi"),
            )
            .toList();
        final onSettings = backend.prompts.last.settings;
        expect(onSettings.bundledInstructions, myTeamNote);
        expect(onSettings.disabled, isEmpty);
        expect(onSettings.omada, isTrue);

        final off = await repo.createChat();
        await writeChatVia(repo, off);
        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(off.state.id),
              userMessage("hi"),
            )
            .toList();
        final offSettings = backend.prompts.last.settings;
        expect(offSettings.bundledInstructions, isNull);
        expect(offSettings.disabled, isEmpty);
        expect(offSettings.omada, isFalse);
      },
    );

    test(
      "an Omada-on user project runs under My Team's note, files read on top",
      () async {
        await repoWith(AppSettings()).createProject("team");
        await config.documents.write(
          config.projectSettingsFile(project: "team"),
          '{"omada": true}',
        );
        Directory(
          config.projectWorkspaceDir(project: "team"),
        ).createSync(recursive: true);
        File(
          p.join(config.projectWorkspaceDir(project: "team"), "AGENTS.md"),
        ).writeAsStringSync("team rules");
        final repo = repoWith(AppSettings());
        final chat = await repo.createChat(project: "team");
        await writeChatVia(repo, chat);

        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();

        final settings = backend.prompts.single.settings;
        // The room contract is My Team's, resolved through the Omada answer.
        expect(settings.bundledInstructions, myTeamNote);
        expect(settings.includesUserInstructions, isTrue);
      },
    );

    test(
      "a turn in My Team runs the room note and keeps the task tool",
      () async {
        final repo = repoWith(AppSettings());
        final chat = await repo.createChat(project: "my-team");
        await writeChatVia(repo, chat);

        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();

        final settings = backend.prompts.single.settings;
        expect(settings.project, "my-team");
        expect(settings.disabled, isEmpty);
        expect(settings.bundledInstructions, myTeamNote);
        expect(settings.includesUserInstructions, isTrue);
      },
    );

    test(
      "a project.json omada flag cannot turn Omada on in a built-in",
      () async {
        // A built-in's answer is its spec, so a stray project.json flag must
        // not be read.
        Directory(
          config.projectDir(project: "anonymous"),
        ).createSync(recursive: true);
        await config.documents.write(
          config.projectSettingsFile(project: "anonymous"),
          '{"omada": true}',
        );
        final repo = repoWith(AppSettings());
        final chat = await repo.createChat(project: "anonymous");
        await writeChatVia(repo, chat);

        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();

        final settings = backend.prompts.single.settings;
        expect(settings.omada, isFalse);
        expect(settings.bundledInstructions, contains("anonymous chat"));
      },
    );

    // A draft, not yet on disk, resolves for its own project like a saved chat.
    test("a draft in a built-in project resolves before it is saved", () async {
      final repo = repoWith(
        AppSettings(profile: const Profile(name: "Tea Fan")),
      );
      final chat = await repo.createChat(project: "anonymous");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      final settings = backend.prompts.single.settings;
      expect(settings.project, "anonymous");
      expect(settings.profile, isNull);
      expect(settings.sharedWorkspace, isFalse);
    });

    test(
      "a move ends the shell the chat stood in, and only that one",
      () async {
        final repo = repoWith(AppSettings(defaultProviderId: "anthropic"));
        final chat = await repo.createChat();
        await writeChatVia(repo, chat);

        await repo.moveChat(chat.state.id, "work");

        expect(backend.closedShells, [(chat.state.id, null)]);
        expect(backend.disposed, isEmpty);
      },
    );

    // The note is resolved per turn from where the chat now is, so nothing
    // travels with it.
    test(
      "a moved chat's next turn leaves the built-in's note behind",
      () async {
        final repo = repoWith(
          AppSettings(profile: const Profile(name: "Tea Fan")),
        );
        final chat = await repo.createChat(project: "my-team");
        await writeChatVia(repo, chat);

        await repo.moveChat(chat.state.id, "work");
        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();

        final settings = backend.prompts.single.settings;
        expect(settings.project, "work");
        expect(settings.bundledInstructions, isNull);
      },
    );

    // A running turn would remake the directories about to move under the
    // project it left.
    test("a move ends a running turn before it moves anything", () async {
      final repo = repoWith(AppSettings(defaultProviderId: "anthropic"));
      final chat = await repo.createChat();
      await writeChatVia(repo, chat);
      backend.hold = Completer<void>();
      final turn = repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();
      await pumpEventQueue();

      await repo.moveChat(chat.state.id, "work");
      backend.hold!.complete();
      await turn;

      expect(backend.aborted, [chat.state.id]);
      expect(backend.closedShells, [(chat.state.id, null)]);
      expect(backend.runningTurns.value, isEmpty);
    });
  });

  // A rename that wrote the whole chat would put back the conversation it read.
  test("renaming writes the title without touching the conversation", () async {
    final repo = repoWith(AppSettings());
    final chat = await repo.createChat(project: "work");
    await writeChatVia(repo, chat);
    await writeChatVia(
      repo,
      chat.copyWith(
        messages: [
          Message(id: "m1", role: MessageRole.user, createdAt: DateTime(2026)),
        ],
      ),
    );

    await repo.retitle(chat.state.id, "Named");

    final loaded = await repo.openChat(chat.state.id);
    expect(loaded.state.title, "Named");
    expect(loaded.state.project, "work");
    expect(loaded.messages, hasLength(1));
    expect((await repo.listChats()).single.title, "Named");
  });

  // The namer holds pre-turn state, so writing it back must not undo the
  // turn's TTL anchor.
  test("renaming keeps the TTL anchor the turn wrote", () async {
    final repo = repoWith(AppSettings(tempChatTtl: TempChatTtl.hours24));
    final chat = await repo.createChat();
    final anchored = await repo.saveState(chat.state);
    expect(anchored.tempTtlExpiresAt, isNotNull);

    await repo.retitle(chat.state.id, "Named");

    final loaded = await repo.openChat(chat.state.id);
    expect(loaded.state.title, "Named");
    expect(loaded.state.tempTtlSince, anchored.tempTtlSince);
    expect(loaded.state.tempTtlExpiresAt, anchored.tempTtlExpiresAt);
  });

  test("pinning from a copy made before a rename keeps the name", () async {
    final repo = repoWith(AppSettings());
    final before = (await repo.createChat()).state;
    await repo.retitle(before.id, "Named");

    final pinned = await repo.pinChat(before.id, before);

    expect(pinned.title, "Named");
    expect(pinned.pinned, isTrue);
    expect((await repo.loadState(before.id))?.title, "Named");
  });

  // An anonymous chat defaults to a 24h TTL, but a chat's own override still
  // wins.
  group("an anonymous chat's TTL", () {
    test("defaults to 24h even with the app default off", () async {
      final repo = repoWith(AppSettings());
      final chat = await repo.createChat(project: "anonymous");

      final anchored = await repo.saveState(chat.state);

      expect(anchored.tempTtlSince, isNotNull);
      expect(
        anchored.tempTtlExpiresAt!.difference(anchored.tempTtlSince!),
        const Duration(hours: 24),
      );
    });

    test("a per-chat override still wins", () async {
      final repo = repoWith(AppSettings());
      final chat = await repo.createChat(project: "anonymous");
      await repo.saveMeta(
        chat.state.id,
        ChatMeta(tempChatTtl: TempChatTtl.off),
      );

      final anchored = await repo.saveState(chat.state);

      expect(anchored.tempTtlSince, isNull);
      expect(anchored.tempTtlExpiresAt, isNull);
    });
  });

  group("naming a chat", () {
    ChatRepository repoWithTitleModel() => repoWith(
      AppSettings(titleProviderId: "anthropic", titleModelId: "claude-haiku-3"),
    );

    test("with no title model configured, nothing is asked", () async {
      final repo = repoWith(AppSettings());

      expect(await repo.suggestTitle("hello"), isNull);
      expect(backend.questions, isEmpty);
    });

    test(
      "the title model is asked about the message, and cleaned up after",
      () async {
        final repo = repoWithTitleModel();
        backend.scriptedAnswer = '"Fixing the parser."';

        expect(
          await repo.suggestTitle("the parser is broken"),
          "Fixing the parser",
        );
        expect(
          backend.questions.single.prompt,
          contains("the parser is broken"),
        );
        expect(backend.questions.single.provider, "anthropic");
        expect(backend.questions.single.model, "claude-haiku-3");
      },
    );

    test("a message with nothing in it is not worth a call", () async {
      final repo = repoWithTitleModel();

      expect(await repo.suggestTitle("   "), isNull);
      expect(backend.questions, isEmpty);
    });
  });

  test("an attachment saved as a part reads back with its bytes", () async {
    final repo = repoWith(AppSettings());
    final chat = await repo.createChat();

    final parts = await repo.saveAttachments(chat.state.id, [
      testAttachment("notes.txt"),
    ]);
    final file = parts.single as FilePart;

    expect(file.filename, "notes.txt");
    expect(file.mimeType, "text/plain");
    expect(await repo.readResource(chat.state.id, file.resource), [104, 105]);
    expect(
      Directory(config.resourcesDir(chat.state.id)).listSync(),
      hasLength(1),
    );
  });

  // The library is user-editable, so a reference's meaning is recorded at
  // compose time.
  test("a composed prompt records what its references meant", () async {
    final repo = repoWith(
      AppSettings(),
      library: PromptLibrary([
        PromptDocument.parse(
          CompletionKind.skill,
          "review",
          "---\ndescription: d\n---\n\nLook at it.",
        ),
      ]),
    );

    final prompt = repo.composeUserPrompt("/review the parser");

    expect(prompt.plainText, "/review the parser");
    expect(prompt.references, ["/review"]);
  });

  test("a reference the library does not know records nothing", () async {
    final repo = repoWith(AppSettings());

    expect(repo.composeUserPrompt("/etc/hosts is where?").references, isEmpty);
  });

  /// The sync layer's two arms that pairing never reaches: a chat moved between
  /// projects, and its own overrides changing.
  test("a rewind drops the state of the cards it took away, and sm.json is "
      "written only when asked", () async {
    final repo = repoWith(AppSettings());
    Message reply(String id) => Message(
      id: id,
      role: MessageRole.assistant,
      createdAt: DateTime(2026),
      parts: [
        MessagePart.toolResult(
          result: ToolResult(callId: "c-$id", returnCode: 0, output: ""),
        ),
      ],
    );
    final empty = await repo.createChat();
    final chat = empty.copyWith(messages: [reply("r1"), reply("r2")]);
    await writeChatVia(repo, chat);
    final id = chat.state.id;
    await repo.cards.move(id, "c-r1", {"page": 1});
    await repo.cards.move(id, "c-r2", {"page": 2});
    expect(File(config.cardStatesFile(id)).existsSync(), isFalse);

    final rewound = await repo.deleteThread(await repo.openChat(id), "r2");
    expect(rewound.cardStates.of("c-r1"), {"page": 1});
    expect(rewound.cardStates.of("c-r2"), isNull);

    await repo.cards.save();
    final onDisk = await FileChatStore(config).loadCardStates(id);
    expect(onDisk.of("c-r1"), {"page": 1});
    expect(onDisk.of("c-r2"), isNull);
  });

  test("a deleted chat's card save does not bring its folder back", () async {
    final repo = repoWith(AppSettings());
    final chat = await savedChat(repo);
    final id = chat.state.id;
    final dir = config.chatDir(id);
    await repo.cards.move(id, "call-1", {"page": 1});
    final store = FileChatStore(config);

    await repo.deleteChat(id);
    await store.saveCardStates(id, CardStates.none.moved("call-1", {})!);

    expect(Directory(dir).existsSync(), isFalse);
  });

  test("a chat's card states are written once its cards sit still", () {
    fakeAsync((async) {
      final store = FakeChatStore();
      final repo = ChatRepository(store, backend, AppData(config));
      repo.cards.move("c1", "call-1", {"page": 1});
      async.elapse(ChatCardStates.saveDelay - const Duration(seconds: 1));
      repo.cards.move("c1", "call-1", {"page": 2});
      async.elapse(ChatCardStates.saveDelay - const Duration(seconds: 1));
      expect(store.cardStates, isEmpty);

      async.elapse(const Duration(seconds: 1));
      expect(store.cardStates["c1"]!.of("call-1"), {"page": 2});
    });
  });

  group("the change feed", () {
    /// A saved chat with the feed already listening over it.
    Future<({String chatId, List<RepoEvent> seen, ChatRepository repo})>
    watchIt() async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      final seen = <RepoEvent>[];
      repo.changes.listen(seen.add);
      return (repo: repo, chatId: chat.state.id, seen: seen);
    }

    test("reports what the change feed carries", () async {
      final record = ChatRecord.turnEnd(messageId: "m1", reason: TurnEnd.done);

      var feed = await watchIt();
      await feed.repo.append(feed.chatId, [record]);
      await pumpEventQueue();
      expect(feed.seen.whereType<Appended>().single.chatId, feed.chatId);
      expect(feed.seen.whereType<Appended>().single.records, [record]);

      // A retitle is a state change carrying the new state.
      feed = await watchIt();
      await feed.repo.retitle(feed.chatId, "Renamed");
      await pumpEventQueue();
      expect(feed.seen.whereType<StateChanged>().last.state.title, "Renamed");

      // A chat's own overrides are their own event.
      feed = await watchIt();
      await feed.repo.saveMeta(feed.chatId, ChatMeta(model: "qwen-2.5"));
      await pumpEventQueue();
      expect(feed.seen.whereType<MetaChanged>().single.chatId, feed.chatId);

      feed = await watchIt();
      await feed.repo.moveChat(feed.chatId, "work");
      await pumpEventQueue();
      expect(feed.seen.whereType<Moved>().single.chatId, feed.chatId);
      expect(feed.seen.whereType<Moved>().single.project, "work");

      feed = await watchIt();
      await feed.repo.deleteChat(feed.chatId);
      await pumpEventQueue();
      expect(feed.seen.whereType<Deleted>().single.chatId, feed.chatId);

      // A setting a row writes is a project change as a page's save is.
      feed = await watchIt();
      await feed.repo.putProjectSettings(null, {SettingKeys.citations: false});
      await pumpEventQueue();
      expect(
        feed.seen.whereType<ProjectSettingsChanged>().single.project,
        isNull,
      );
    });
  });

  test("a turn's policy reads the settings as they are now, not as the turn "
      "began", () async {
    final repo = repoWith(AppSettings());
    final chat = await repo.createChat(project: "work");
    await writeChatVia(repo, chat);
    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("go"),
        )
        .toList();
    final policy = backend.prompts.last.settings.policy;
    expect((await policy()).permissions, isEmpty);
    expect(
      backend.prompts.last.settings.approveMode,
      isNull,
      reason: "nothing pins the mode, so the turn reads the chat's live",
    );
    expect((await policy()).approveMode, ApproveMode.auto);

    const podman = PermissionRule(
      tool: "bash",
      pattern: "podman *",
      decision: PermissionDecision.allow,
    );
    await seedHereDoc(
      config,
      ProjectSettings(
        permissions: [podman],
        writableDirs: ["~/.local/share"],
      ).doc,
      project: "work",
    );
    await seedHere(config, {SettingKeys.sandbox: false}, defaultProject: true);
    await repo.saveMeta(
      chat.state.id,
      ChatMeta(approveMode: ApproveMode.never),
    );

    final now = await policy();
    expect(now.permissions, [podman]);
    expect(now.permissions.single.origin, PermissionTier.project);
    expect(now.writableDirs, ["~/.local/share"]);
    expect(now.sandboxed, isFalse);
    expect(now.approveMode, ApproveMode.never);

    await repo.saveMeta(chat.state.id, ChatMeta(sandbox: true));
    expect(
      (await policy()).sandboxed,
      isTrue,
      reason: "the chat's own answer is over the project's",
    );
  });

  test("a folder granted at two tiers reaches the turn once", () async {
    final repo = repoWith(AppSettings());
    final chat = await repo.createChat(project: "work");
    await writeChatVia(repo, chat);
    await repo
        .sendPrompt(
          participant: "athena",
          ConversationRef.chat(chat.state.id),
          userMessage("go"),
        )
        .toList();
    final policy = backend.prompts.last.settings.policy;
    await seedHere(config, {
      SettingKeys.writableDirs: ["/srv/repo", "/srv/data"],
    }, project: "work");
    await repo.saveMeta(chat.state.id, ChatMeta(writableDirs: ["/srv/repo"]));

    expect((await policy()).writableDirs, ["/srv/repo", "/srv/data"]);
  });

  test("the project's folder is granted and named, not inherited", () async {
    final repo = repoWith(AppSettings(), projectFolders: _RecordingFolders());
    final chat = await repo.createChat(project: "work");
    final other = await repo.createChat(project: "other");
    await writeChatVia(repo, chat);
    await writeChatVia(repo, other);
    final app = tempDir().path;
    final defaults = tempDir().path;
    await seedHere(config, {SettingKeys.projectFolder: app}, project: "work");
    await seedHere(config, {
      SettingKeys.projectFolder: defaults,
    }, defaultProject: true);
    Future<TurnSettings> settingsOf(String id) async {
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(id),
            userMessage("go"),
          )
          .toList();
      return backend.prompts.last.settings;
    }

    final work = await settingsOf(chat.state.id);
    expect(work.projectFolder?.path, app);
    expect((await work.policy()).writableDirs, contains(app));
    final elsewhere = await settingsOf(other.state.id);
    expect(elsewhere.projectFolder, isNull);
    expect((await elsewhere.policy()).writableDirs, isNot(contains(defaults)));
  });

  test("a chat's pull requests outlive a save from an older copy, and undo "
      "no rename", () async {
    const pr = PullRequest(
      url: "https://github.com/me/app/pull/1",
      number: 1,
      title: "One",
      state: PullRequestState.open,
    );
    final repo = repoWith(AppSettings());
    final before = (await repo.createChat()).state;
    await repo.retitle(before.id, "Renamed");

    await repo.setPullRequests(before.id, [pr]);
    final after = (await repo.loadState(before.id))!;
    expect(after.title, "Renamed");
    expect(after.pullRequests, [pr]);

    expect((await repo.saveState(before)).pullRequests, [pr]);
  });

  group("the worktrees in a chat's workspace", () {
    late _RecordingFolders worktrees;
    late ChatRepository repo;
    setUp(() async {
      worktrees = _RecordingFolders();
      repo = repoWith(AppSettings(), projectFolders: worktrees);
      await repo.createProject("work");
    });

    test("are reaped before the chat's workspace goes", () async {
      final chat = await repo.createChat(project: "work");
      await writeChatVia(repo, chat);
      final workspace = config.workspaceDir(chat.state.id, project: "work");
      Directory(workspace).createSync(recursive: true);

      await repo.deleteChat(chat.state.id);

      expect(worktrees.calls, [("reap", workspace, true)]);
    });

    test("are reaped before the project's workspace goes", () async {
      final workspace = config.projectWorkspaceDir(project: "work");
      Directory(workspace).createSync(recursive: true);
      await repo.deleteProject("work");
      expect(worktrees.calls, [("reap", workspace, true)]);
    });

    test("are repaired where a moved chat's workspace went", () async {
      final chat = await repo.createChat();
      await writeChatVia(repo, chat);
      Directory(config.workspaceDir(chat.state.id)).createSync(recursive: true);

      await repo.moveChat(chat.state.id, "work");

      final moved = config.workspaceDir(chat.state.id, project: "work");
      expect(worktrees.calls, [("repair", moved, true)]);
    });
  });

  group("a chat being deleted", () {
    late _HeldProjectStore store;
    late ChatRepository repo;
    setUp(() {
      store = _HeldProjectStore(config);
      repo = repoWith(AppSettings(), store: store);
    });

    /// A saved chat in "work" holding a `meta.json`, with every event it
    /// reports seen.
    Future<(String, List<RepoEvent>)> chatWithMeta() async {
      final chat = await repo.createChat(project: "work");
      await writeChatVia(repo, chat);
      final id = chat.state.id;
      await repo.saveMeta(id, ChatMeta(model: "qwen-2.5"));
      final seen = <RepoEvent>[];
      final sub = repo.changes.listen(seen.add);
      addTearDown(sub.cancel);
      return (id, seen);
    }

    /// Nothing of the chat left in either project, and only the delete
    /// reported: the save that raced it landed nowhere.
    void expectDeleted(String id, List<RepoEvent> seen) {
      expect(
        Directory(config.chatDir(id, project: "work")).existsSync(),
        isFalse,
      );
      expect(
        Directory(config.chatDir(id)).existsSync(),
        isFalse,
        reason: "the save made the chat again in the default project",
      );
      expect(seen.whereType<MetaChanged>(), isEmpty);
      expect(seen.whereType<Deleted>(), hasLength(1));
    }

    test("a save queued behind a delete does not land", () async {
      final (id, seen) = await chatWithMeta();
      final release = store.holdNext();
      final deleting = repo.deleteChat(id);
      await pumpEventQueue();

      final saving = repo.saveMeta(id, ChatMeta(model: "other"));
      await pumpEventQueue();
      release();
      await deleting;
      await saving;
      await pumpEventQueue();

      expectDeleted(id, seen);
    });

    test("a save that answers while the delete runs does not land", () async {
      final (id, seen) = await chatWithMeta();
      final releaseSave = store.holdNext();
      final saving = repo.saveMeta(id, ChatMeta(model: "other"));
      await pumpEventQueue();

      // Under way: marked going, and waiting on the save's turn.
      final deleting = repo.deleteChat(id);
      await pumpEventQueue();
      releaseSave();
      await saving;
      await deleting;
      await pumpEventQueue();

      expectDeleted(id, seen);
    });

    test("a save racing its project's delete does not make the project "
        "again", () async {
      final (id, _) = await chatWithMeta();
      final releaseSave = store.holdNext();
      final saving = repo.saveMeta(id, ChatMeta(model: "other"));
      await pumpEventQueue();

      final deleting = repo.deleteProject("work");
      await pumpEventQueue();
      releaseSave();
      await saving;
      await deleting;
      await pumpEventQueue();

      expect(
        Directory(config.projectDir(project: "work")).existsSync(),
        isFalse,
      );
      expect(await repo.listProjects(), isNot(contains("work")));
    });

    test("a project's settings written after its delete do not make it "
        "again", () async {
      await chatWithMeta();
      await repo.deleteProject("work");

      expect(
        await repo.putProjectSettings("work", {SettingKeys.citations: false}),
        "work is no longer a project here",
      );
      await expectLater(
        repo.saveProjectSettings("work", ProjectSettings()),
        throwsA(isA<RemoteWriteFailed>()),
      );
      expect(
        Directory(config.projectDir(project: "work")).existsSync(),
        isFalse,
      );
    });

    test("a save racing a move lands with the chat where it went", () async {
      final (id, _) = await chatWithMeta();
      final releaseSave = store.holdNext();
      final saving = repo.saveMeta(id, ChatMeta(model: "other"));
      await pumpEventQueue();

      final moving = repo.moveChat(id, null);
      await pumpEventQueue();
      releaseSave();
      await saving;
      await moving;

      expect(
        Directory(config.chatDir(id, project: "work")).existsSync(),
        isFalse,
      );
      expect((await repo.loadMeta(id)).model, "other");
      expect(File("${config.chatDir(id)}/meta.json").existsSync(), isTrue);
    });
  });

  group("a rule written from a banner answer", () {
    test(
      "\"Allow in Chat\" writes the derived rule on the chat's meta.json",
      () async {
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        await repo.respondApproval(
          chat.state.id,
          "approval-1",
          ApprovalResponse.alwaysAllowChat,
          approval: ToolApproval(
            id: "approval-1",
            toolName: "bash",
            argumentsText: "git checkout -b foo",
          ),
        );
        final meta = await repo.loadMeta(chat.state.id);
        expect(meta.permissions, hasLength(1));
        expect(meta.permissions.single.tool, "bash");
        expect(meta.permissions.single.pattern, "git checkout *");
        expect(meta.permissions.single.decision, PermissionDecision.allow);
        // The answer travels whole; the waiting turn derives the same rule from
        // the approval.
        expect(
          backend.approvals.single.response,
          ApprovalResponse.alwaysAllowChat,
        );
      },
    );

    test(
      "\"Allow in Project\" writes the rule on the project's project.json",
      () async {
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        await repo.respondApproval(
          chat.state.id,
          "approval-2",
          ApprovalResponse.alwaysAllowProject,
          approval: ToolApproval(
            id: "approval-2",
            toolName: "webfetch",
            argumentsText: "https://docs.example.com/guide",
          ),
        );
        final settings = settingsIn(
          config,
        ).projectAt(SettingsOrigin.here, project: chat.state.project);
        expect(settings.permissions, hasLength(1));
        // The standing answer is the webfetch star, covering the tool and
        // fetcher commands alike.
        expect(settings.permissions.single.tool, "webfetch");
        expect(settings.permissions.single.pattern, "*");
        final chatMeta = await repo.loadMeta(chat.state.id);
        expect(chatMeta.permissions, isEmpty);
      },
    );

    test(
      "pressing Always twice on the same head does not stack the rule",
      () async {
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        ToolApproval banner(String id) => ToolApproval(
          id: id,
          toolName: "bash",
          argumentsText: "cd repo && git log",
        );
        await repo.respondApproval(
          chat.state.id,
          "a-1",
          ApprovalResponse.alwaysAllowChat,
          approval: banner("a-1"),
        );
        await repo.respondApproval(
          chat.state.id,
          "a-2",
          ApprovalResponse.alwaysAllowChat,
          approval: banner("a-2"),
        );
        final meta = await repo.loadMeta(chat.state.id);
        expect(meta.permissions, hasLength(1));
      },
    );

    test(
      "a re-prompt's dir grant lands in the tier the answer named",
      () async {
        ToolApproval asked(String id, String dir) => ToolApproval(
          id: id,
          toolName: "bash",
          argumentsText: "writing $dir",
          deniedDirs: [dir],
        );

        // Always in Chat: the chat's dirs, granted once.
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        await repo.respondApproval(
          chat.state.id,
          "d-1",
          ApprovalResponse.alwaysAllowChat,
          approval: asked("d-1", "/home/yiannis/Projects/x"),
        );
        final meta = await repo.loadMeta(chat.state.id);
        expect(meta.writableDirs, ["/home/yiannis/Projects/x"]);
        // No command rule: the prose varies every turn and would claim to
        // allow what it cannot name.
        expect(meta.permissions, isEmpty);
        expect(
          backend.approvals.single.response,
          ApprovalResponse.alwaysAllowChat,
        );

        // Always in Project: the project's dirs, and not the chat's.
        final other = repoWith(AppSettings());
        final projected = await savedChat(other);
        await other.respondApproval(
          projected.state.id,
          "d-2",
          ApprovalResponse.alwaysAllowProject,
          approval: asked("d-2", "/home/yiannis/Projects/y"),
        );
        final settings = settingsIn(
          config,
        ).projectAt(SettingsOrigin.here, project: projected.state.project);
        expect(settings.writableDirs, ["/home/yiannis/Projects/y"]);
        expect(
          (await other.loadMeta(projected.state.id)).writableDirs,
          isEmpty,
        );
      },
    );

    test("the same dir twice is not stacked", () async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      Future<void> answer(String id) => repo.respondApproval(
        chat.state.id,
        id,
        ApprovalResponse.alwaysAllowChat,
        approval: ToolApproval(
          id: id,
          toolName: "bash",
          deniedDirs: const ["/home/yiannis/Projects/x"],
        ),
      );
      await answer("d-3");
      await answer("d-4");
      final meta = await repo.loadMeta(chat.state.id);
      expect(meta.writableDirs, hasLength(1));
    });

    test(
      "add_directory's always answer lands in the tier's writableDirs",
      () async {
        // The grant request carries its directory in `deniedDirs`: dirs,
        // never a rule.
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        await repo.respondApproval(
          chat.state.id,
          "ad-1",
          ApprovalResponse.alwaysAllowChat,
          approval: ToolApproval(
            id: "ad-1",
            toolName: "add_directory",
            argumentsText: "/home/yiannis",
            deniedDirs: const ["/home/yiannis"],
          ),
        );
        final meta = await repo.loadMeta(chat.state.id);
        expect(meta.writableDirs, ["/home/yiannis"]);
        expect(meta.permissions, isEmpty);
      },
    );

    test("a re-prompt naming the app's own data persists nothing", () async {
      // This is the re-prompt's door, filtered where the answer would outlive
      // the turn.
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      final inside = "${config.dataDir}/projects";
      await repo.respondApproval(
        chat.state.id,
        "ad-2",
        ApprovalResponse.alwaysAllowChat,
        approval: ToolApproval(
          id: "ad-2",
          toolName: "add_directory",
          argumentsText: inside,
          deniedDirs: [inside],
        ),
      );
      final meta = await repo.loadMeta(chat.state.id);
      expect(meta.writableDirs, isEmpty);
      expect(meta.permissions, isEmpty);
    });

    test(
      "an always answer the disk will not keep still reaches the turn",
      () async {
        config = tempConfig();
        final repo = repoWith(AppSettings());
        final chat = await savedChat(repo);
        TrackedDisk.refuseWriteTo = "meta.json";
        addTearDown(() => TrackedDisk.refuseWriteTo = null);
        await repo.respondApproval(
          chat.state.id,
          "approval-4",
          ApprovalResponse.alwaysAllowChat,
          approval: ToolApproval(
            id: "approval-4",
            toolName: "bash",
            argumentsText: "git status",
          ),
        );
        expect(TrackedDisk.refuseWriteTo, isNull, reason: "the save was tried");
        final meta = await repo.loadMeta(chat.state.id);
        expect(meta.permissions, isEmpty, reason: "the refused write was it");
        expect(
          backend.approvals.single.response,
          ApprovalResponse.alwaysAllowChat,
        );
      },
    );

    test("a plain allow writes nothing anywhere", () async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      await repo.respondApproval(
        chat.state.id,
        "approval-3",
        ApprovalResponse.allow,
        approval: ToolApproval(
          id: "approval-3",
          toolName: "bash",
          argumentsText: "python3 run.py",
        ),
      );
      final chatMeta = await repo.loadMeta(chat.state.id);
      expect(chatMeta.permissions, isEmpty);
    });

    test("the composed rules carry the tier they were read from", () async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      await repo.saveMeta(
        chat.state.id,
        ChatMeta(
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "chat rule *",
              decision: PermissionDecision.allow,
            ),
          ],
        ),
      );
      // The default project's rules, saved through the documents copy the
      // repository reads.
      await config.documents.write(
        config.projectSettingsFile(project: null),
        jsonEncode({
          "permissions": [
            {"tool": "bash", "pattern": "project rule *", "decision": "deny"},
          ],
        }),
      );

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("go"),
          )
          .toList();

      final byPattern = {
        for (final r
            in (await backend.prompts.last.settings.policy()).permissions)
          r.pattern: r,
      };
      expect(byPattern["chat rule *"]!.origin, PermissionTier.chat);
      // In the default project, the chat's project settings and the default
      // project's are one file: the same read stamped twice, with the app's
      // stamp standing.
      expect(
        byPattern["project rule *"]!.origin,
        PermissionTier.defaultProject,
      );
    });

    test("the rule the next turn reads covers the bare command", () async {
      // Always on a bare command derives `git status *`, which must match the
      // bare `git status`.
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      await repo.respondApproval(
        chat.state.id,
        "a-4",
        ApprovalResponse.alwaysAllowChat,
        approval: ToolApproval(
          id: "a-4",
          toolName: "bash",
          argumentsText: "git status",
        ),
      );
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("again"),
          )
          .toList();

      final rules = (await backend.prompts.last.settings.policy()).permissions;
      expect(rules.map((r) => r.pattern), contains("git status *"));
    });

    test("Always on leaving the sandbox writes a no-sandbox rule for the "
        "command's words", () async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      await repo.respondApproval(
        chat.state.id,
        "d-6",
        ApprovalResponse.alwaysAllowProject,
        approval: const ToolApproval(
          id: "d-6",
          toolName: "bash",
          argumentsText: "podman version 2>&1 | head -5",
          unsandboxed: true,
        ),
      );
      final settings = settingsIn(
        config,
      ).projectAt(SettingsOrigin.here, project: chat.state.project);
      final rule = settings.permissions.single;
      expect(rule.pattern, "podman version *");
      expect(rule.unconfined, isTrue);
      expect(
        rule.decision,
        isNull,
        reason: "the asking is left to whatever already decides it",
      );
    });
  });

  group("an imported chat", () {
    Future<(ChatRepository, String)> imported() async {
      final repo = repoWith(AppSettings());
      final chat = await savedChat(repo);
      await repo.saveState(chat.state.copyWith(imported: true));
      return (repo, chat.state.id);
    }

    test("sends nothing to the backend", () async {
      final (repo, id) = await imported();

      await expectLater(
        repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(id),
              userMessage("hi"),
            )
            .toList(),
        throwsStateError,
      );
      expect(backend.prompts, isEmpty);
    });

    test("carries no turn on and compacts nothing", () async {
      final (repo, id) = await imported();

      await expectLater(
        repo
            .resumeTurn(ConversationRef.chat(id), participant: "athena")
            .toList(),
        throwsStateError,
      );
      await expectLater(
        repo.compact(
          ConversationRef.chat(id),
          viewer: "athena",
          history: const [],
          compactions: const [],
          instructions: null,
        ),
        throwsStateError,
      );
      expect(backend.compactionCalls, isEmpty);
    });

    test("runs once it is enabled", () async {
      final (repo, id) = await imported();
      final state = (await repo.loadState(id))!;
      await repo.saveState(state.copyWith(imported: false));

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts, hasLength(1));
    });
  });

  group("a chat on a paired device", () {
    const chatId = "remote-1";
    final home = SettingsOrigin.device("device-1");

    test(
      "reads the window its home published, held to that home's Total Context",
      () async {
        final app = TestApp.create();
        addTearDown(app.dispose);
        final data = app.container.read(appDataProvider);
        await data.update(
          SettingAddress.chat(home, chatId),
          change: (doc) =>
              doc.putRaw("contextWindows", {"*": 200000, "researcher": 32000}),
        );
        await data.update(
          SettingAddress.app(home),
          change: (doc) => doc.setAll({
            SettingKeys.totalContext: 400000,
            SettingKeys.autoCompactPercent: 50,
          }),
        );
        app.repo.remote = FakeRunsOn("device-1");
        // This device's own Total Context and threshold are not the chat's.
        await app.container
            .read(appSettingsProvider.notifier)
            .edit(
              (s) => s
                ..totalContext = 1000000
                ..autoCompactPercent = 90,
            );

        expect(await app.repo.contextWindowOf(chatId), 200000);
        // The home device's half of the 200K window it published.
        expect(await app.repo.fillsContext(chatId, 100000), isTrue);
        expect(await app.repo.fillsContext(chatId, 99999), isFalse);
        expect(
          await app.repo.contextWindowOf(chatId, participant: "researcher"),
          32000,
        );
        // A user with no window of its own is the chat's own model's.
        expect(
          await app.repo.contextWindowOf(chatId, participant: "writer"),
          200000,
        );

        await data.update(
          SettingAddress.app(home),
          change: (doc) => doc.setAll({SettingKeys.totalContext: 100000}),
        );
        expect(await app.repo.contextWindowOf(chatId), 100000);
      },
    );

    test(
      "publishes the windows it resolved with the chat's settings",
      () async {
        final app = TestApp.create(
          library: PromptLibrary([
            AgentDefinition.of(
              PromptDocument.parse(
                CompletionKind.agent,
                "researcher",
                "---\ndescription: d\n---\n\nBody.",
              ),
            ).withPreferredLlm((
              providerId: testProviderId,
              modelId: "claude-haiku-3",
            )).document!,
          ]),
        );
        addTearDown(app.dispose);
        app.backend.windowHolder["claude-sonnet-4"] = 200000;
        app.backend.windowHolder["claude-haiku-3"] = 32000;
        await app.seedSettings(
          AppSettings(
            defaultProviderId: testProviderId,
            defaultModelId: "claude-sonnet-4",
            llmProviders: [testProvider],
          ),
        );
        final chat = await app.seedChat();

        await app.repo.publishContextWindows(chat.state.id);

        final doc = app.container
            .read(appDataProvider)
            .document(SettingAddress.chat(SettingsOrigin.here, chat.state.id));
        expect(doc.raw["contextWindows"], {"*": 200000, "researcher": 32000});
      },
    );
  });
}

/// A store whose look for a chat's project can be held, so a save and a
/// delete are made to overlap.
class _HeldProjectStore extends FileChatStore {
  _HeldProjectStore(super.config);

  final _holds = <Completer<void>>[];

  /// Holds the next look for a project until the returned function is called.
  void Function() holdNext() {
    final held = Completer<void>();
    _holds.add(held);
    addTearDown(() {
      if (!held.isCompleted) held.complete();
    });
    return held.complete;
  }

  @override
  Future<String?> projectOf(String chatId) async {
    if (_holds.isNotEmpty) await _holds.removeAt(0).future;
    return super.projectOf(chatId);
  }
}

/// The host's folders, recording each worktree call instead of running git.
class _RecordingFolders implements ProjectFolders {
  static const _host = HostProjectFolders(
    UnavailableShell(),
    LocalFileSystem(),
  );

  final calls = <(String, String, bool)>[];

  @override
  bool get offered => _host.offered;

  @override
  ProjectFolder? of(String? path) => _host.of(path);

  @override
  Future<void> repair({required String under}) async =>
      calls.add(("repair", under, Directory(under).existsSync()));

  @override
  Future<void> reap({required String under}) async =>
      calls.add(("reap", under, Directory(under).existsSync()));
}
