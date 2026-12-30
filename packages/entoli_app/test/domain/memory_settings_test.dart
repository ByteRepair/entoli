import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/tristate.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late Directory tmp;
  late AppConfig config;
  late FakeBackend backend;

  ChatRepository repoWith(AppSettings settings) {
    final data = AppData(config);
    return ChatRepository(
      FileChatStore(config, data),
      backend,
      data,
      appSettings: (_) => settings,
    );
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("memory_settings_test_");
    config = AppConfig.forDirectory(const LocalFileSystem(), tmp.path);
    Directory(config.chatsDir()).createSync(recursive: true);
    backend = FakeBackend();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// A project whose directory exists, which saving its settings and running
  /// its chats both need.
  void makeProject(String name) =>
      Directory(config.projectDir(project: name)).createSync(recursive: true);

  group("settings round-trip", () {
    // Defaults write nothing, so a settings.json from before the feature stays
    // as it was.
    test("defaults leave no trace", () async {
      await settingsIn(config).writeAll(
        AppSettings().doc,
        const SettingAddress.app(SettingsOrigin.here),
      );
      final file = File(config.settingsFile);
      final json = file.existsSync()
          ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic>
          : const <String, dynamic>{};
      for (final key in [
        "instructionImports",
        "nestedInstructions",
        "autoMemory",
        "memoryRecall",
        "memoryExtraction",
        "memoryAgentTool",
        "memoryModelId",
        "memoryProviderId",
      ]) {
        expect(json.containsKey(key), isFalse, reason: key);
      }
    });

    test("a project that says nothing inherits", () {
      expect(ProjectSettings.fromJson({}).memory, Tristate.inherit);
    });
  });

  group("turn-time resolution", () {
    test("auto-memory off resolves to a turn with no store", () async {
      final repo = repoWith(AppSettings(autoMemory: false));
      final chat = await repo.createChat();

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      final memory = backend.prompts.single.settings.memory;
      expect(memory.autoMemory, isFalse);
      expect(memory.memoryDir, isNull);
      expect(memory.bgModel, isNull);
      // The AGENTS.md half travels with the turn whatever the store says.
      expect(memory.imports, isTrue);
      expect(memory.nested, isTrue);
    });

    test("the instruction answers travel with the turn", () async {
      final repo = repoWith(
        AppSettings(
          instructionImports: false,
          nestedInstructions: false,
          autoMemory: false,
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

      final memory = backend.prompts.single.settings.memory;
      expect(memory.imports, isFalse);
      expect(memory.nested, isFalse);
      expect(memory.autoMemory, isFalse);
      expect(memory.memoryDir, isNull);
    });

    test("by default the store is on, the default project's, and a toggle-less "
        "project's too", () async {
      final repo = repoWith(AppSettings());
      final chat = await repo.createChat();

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      final memory = backend.prompts.single.settings.memory;
      expect(memory.autoMemory, isTrue);
      expect(memory.memoryDir, config.memoryDir());

      // A project without its own toggle shares the default store.
      final other = await repo.createChat(project: "proj");
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(other.state.id),
            userMessage("hi"),
          )
          .toList();
      expect(
        backend.prompts.last.settings.memory.memoryDir,
        config.memoryDir(),
      );
    });

    test("a project with its own toggle keeps its own store", () async {
      makeProject("proj");
      await settingsIn(config).writeAll(
        ProjectSettings(memory: Tristate.on).doc,
        const SettingAddress.project(SettingsOrigin.here, project: "proj"),
      );
      final repo = repoWith(AppSettings(autoMemory: true));
      final chat = await repo.createChat(project: "proj");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(
        backend.prompts.single.settings.memory.memoryDir,
        config.memoryDir(project: "proj"),
      );
    });

    test("a project set to off has no memory", () async {
      makeProject("proj");
      await settingsIn(config).writeAll(
        ProjectSettings(memory: Tristate.off).doc,
        const SettingAddress.project(SettingsOrigin.here, project: "proj"),
      );
      final repo = repoWith(AppSettings(autoMemory: true));
      final chat = await repo.createChat(project: "proj");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.memory, MemorySettings.off);
    });

    test(
      "auto-memory off means no store even where the toggle is on",
      () async {
        makeProject("proj");
        await settingsIn(config).writeAll(
          ProjectSettings(memory: Tristate.on).doc,
          const SettingAddress.project(SettingsOrigin.here, project: "proj"),
        );
        final repo = repoWith(AppSettings(autoMemory: false));
        final chat = await repo.createChat(project: "proj");

        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(chat.state.id),
              userMessage("hi"),
            )
            .toList();

        final memory = backend.prompts.single.settings.memory;
        expect(memory.autoMemory, isFalse);
        expect(memory.memoryDir, isNull);
      },
    );

    test(
      "the sub-gates travel with the turn, on by default where the file says nothing",
      () async {
        // The named-off ones ride off; the unnamed one rides on with the store.
        final repo = repoWith(
          AppSettings(
            autoMemory: true,
            memoryRecall: false,
            memoryExtraction: false,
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

        final memory = backend.prompts.single.settings.memory;
        expect(memory.recall, isFalse);
        expect(memory.extract, isFalse);
        expect(memory.agentTool, isTrue);

        // Nothing named: all three ride on with the store.
        final defaults = repoWith(AppSettings(autoMemory: true));
        final other = await defaults.createChat();
        await defaults
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(other.state.id),
              userMessage("hi"),
            )
            .toList();
        final on = backend.prompts.last.settings.memory;
        expect(on.recall, isTrue);
        expect(on.extract, isTrue);
        expect(on.agentTool, isTrue);
      },
    );

    test("the background model pair travels with the turn", () async {
      final repo = repoWith(
        AppSettings(
          autoMemory: true,
          memoryProviderId: "ollama-cloud",
          memoryModelId: "qwen-2.5",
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

      final memory = backend.prompts.single.settings.memory;
      expect(memory.bgProvider, "ollama-cloud");
      expect(memory.bgModel, "qwen-2.5");
    });

    test(
      "one chat's keep-out does not reach the rest of the project",
      () async {
        final repo = repoWith(AppSettings(autoMemory: true));
        final off = await repo.createChat(meta: ChatMeta(memoryOff: true));
        final on = await repo.createChat();

        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(off.state.id),
              userMessage("hi"),
            )
            .toList();
        await repo
            .sendPrompt(
              participant: "athena",
              ConversationRef.chat(on.state.id),
              userMessage("hi"),
            )
            .toList();

        expect(backend.prompts.first.settings.memory, MemorySettings.off);
        expect(
          backend.prompts.last.settings.memory.memoryDir,
          config.memoryDir(),
        );
      },
    );

    // The chat's off cannot be argued out of by a project that has a store.
    test("the keep-out stands over a project's own store", () async {
      makeProject("proj");
      await settingsIn(config).writeAll(
        ProjectSettings(memory: Tristate.on).doc,
        const SettingAddress.project(SettingsOrigin.here, project: "proj"),
      );
      final repo = repoWith(AppSettings(autoMemory: true));
      final chat = await repo.createChat(
        project: "proj",
        meta: ChatMeta(memoryOff: true),
      );

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.memory, MemorySettings.off);
    });
  });
}
