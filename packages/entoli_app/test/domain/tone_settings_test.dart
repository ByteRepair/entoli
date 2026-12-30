import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/tone.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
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
      const at = SettingAddress.app(SettingsOrigin.here);
      await settingsIn(
        config,
      ).writeAll(AppSettings(tone: Tone.direct, citations: true).doc, at);
      final loaded = settingsIn(config).appAt(SettingsOrigin.here);
      expect(loaded.tone, Tone.direct);
      expect(loaded.citations, isTrue);

      // An unknown name is a later build's, and loads as none.
      final path = config.settingsFile;
      final json =
          jsonDecode(config.documents.read(path)!) as Map<String, dynamic>;
      await config.documents.write(path, jsonEncode(json..["tone"] = "shouty"));
      expect(settingsIn(config).appAt(SettingsOrigin.here).tone, Tone.none);

      await settingsIn(config).writeAll(AppSettings().doc, at);
      final written = jsonDecode(config.documents.read(path)!) as Map;
      expect(written.containsKey("tone"), isFalse);
      expect(written.containsKey("citations"), isFalse);
    },
  );

  test(
    "Made using Entoli is on until turned off, and only off is written",
    () async {
      const at = SettingAddress.app(SettingsOrigin.here);
      expect(
        settingsIn(config).appAt(SettingsOrigin.here).madeUsingEntoli,
        isTrue,
      );

      await settingsIn(
        config,
      ).writeAll(AppSettings(madeUsingEntoli: false).doc, at);
      expect(
        settingsIn(config).appAt(SettingsOrigin.here).madeUsingEntoli,
        isFalse,
      );

      await settingsIn(
        config,
      ).writeAll(AppSettings(madeUsingEntoli: true).doc, at);
      final written =
          jsonDecode(config.documents.read(config.settingsFile)!) as Map;
      expect(written.containsKey("madeUsingEntoli"), isFalse);
    },
  );

  group("turn-time resolution", () {
    /// The settings the turn a chat sends runs under.
    Future<TurnSettings> settingsOf(AppSettings app, {String? project}) async {
      final repo = repoWith(app);
      final chat = await repo.createChat(project: project);
      await repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(chat.state.id),
            userMessage("hi"),
          )
          .toList();
      return backend.prompts.single.settings;
    }

    test("the app's answers travel with the turn", () async {
      final settings = await settingsOf(
        AppSettings(tone: Tone.formal, citations: true),
      );
      expect(settings.tone, Tone.formal);
      expect(settings.citations, isTrue);
      expect(settings.madeUsingEntoli, isTrue);
    });

    test("Made using Entoli travels with the turn", () async {
      final settings = await settingsOf(AppSettings(madeUsingEntoli: false));
      expect(settings.madeUsingEntoli, isFalse);
    });

    test("the project's answer stands over the app's", () async {
      makeProject("proj");
      await settingsIn(config).writeAll(
        ProjectSettings(tone: Tone.kind).doc,
        SettingAddress.project(SettingsOrigin.here, project: "proj"),
      );
      final settings = await settingsOf(
        AppSettings(tone: Tone.direct, citations: true),
        project: "proj",
      );
      expect(settings.tone, Tone.kind);
      // The project only answered the tone; the app's citations stands.
      expect(settings.citations, isTrue);
    });

    test("a project's explicit off stands over the app's on", () async {
      makeProject("proj");
      await settingsIn(config).writeAll(
        ProjectSettings(citations: false).doc,
        SettingAddress.project(SettingsOrigin.here, project: "proj"),
      );
      final settings = await settingsOf(
        AppSettings(citations: true),
        project: "proj",
      );
      expect(settings.citations, isFalse);
    });
  });
}
