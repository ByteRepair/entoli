import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/conversation_ref.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/tone.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late AppConfig config;
  late FakeBackend backend;

  ChatRepository repoWith(AppSettings settings) =>
      ChatRepository(FileChatStore(config), backend, () => settings, config);

  setUp(() {
    config = tempConfig("tone_settings_test_");
    backend = FakeBackend();
  });

  /// A project whose directory exists, which saving its settings and running
  /// its chats both need.
  void makeProject(String name) =>
      Directory(config.projectDir(project: name)).createSync(recursive: true);

  test(
    "the app-level tone and citations round-trip; defaults leave no trace",
    () async {
      await AppSettings(tone: Tone.direct, citations: true).save(config);
      final loaded = AppSettings.load(config);
      expect(loaded.tone, Tone.direct);
      expect(loaded.citations, isTrue);

      // An unknown name is a later build's, and loads as none.
      final path = config.settingsFile;
      final json =
          jsonDecode(config.documents.read(path)!) as Map<String, dynamic>;
      await config.documents.write(path, jsonEncode(json..["tone"] = "shouty"));
      expect(AppSettings.load(config).tone, Tone.none);

      await AppSettings().save(config);
      final written = jsonDecode(config.documents.read(path)!) as Map;
      expect(written.containsKey("tone"), isFalse);
      expect(written.containsKey("citations"), isFalse);
    },
  );

  test(
    "Made using Entoli is on until turned off, and only off is written",
    () async {
      expect(AppSettings.load(config).madeUsingEntoli, isTrue);

      await AppSettings(madeUsingEntoli: false).save(config);
      expect(AppSettings.load(config).madeUsingEntoli, isFalse);

      await AppSettings(madeUsingEntoli: true).save(config);
      final written =
          jsonDecode(config.documents.read(config.settingsFile)!) as Map;
      expect(written.containsKey("madeUsingEntoli"), isFalse);
    },
  );

  group("turn-time resolution", () {
    test("the app's answers travel with the turn", () async {
      final repo = repoWith(AppSettings(tone: Tone.formal, citations: true));
      final chat = await repo.createChat();

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      final settings = backend.prompts.single.settings;
      expect(settings.tone, Tone.formal);
      expect(settings.citations, isTrue);
      expect(settings.madeUsingEntoli, isTrue);
    });

    test("Made using Entoli travels with the turn", () async {
      final repo = repoWith(AppSettings(madeUsingEntoli: false));
      final chat = await repo.createChat();

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.madeUsingEntoli, isFalse);
    });

    test("the project's answer stands over the app's", () async {
      makeProject("proj");
      await ProjectSettings(tone: Tone.kind).save(config, project: "proj");
      final repo = repoWith(AppSettings(tone: Tone.direct, citations: true));
      final chat = await repo.createChat(project: "proj");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      final settings = backend.prompts.single.settings;
      expect(settings.tone, Tone.kind);
      // The project only answered the tone; the app's citations stands.
      expect(settings.citations, isTrue);
    });

    test("a project's explicit off stands over the app's on", () async {
      makeProject("proj");
      await ProjectSettings(citations: false).save(config, project: "proj");
      final repo = repoWith(AppSettings(citations: true));
      final chat = await repo.createChat(project: "proj");

      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();

      expect(backend.prompts.single.settings.citations, isFalse);
    });
  });
}
