import "dart:convert";
import "dart:io";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/migrations.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_core/model/tristate.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

/// The settings files as they were written before the store and its stamps:
/// `modified` a bare number per key. The readers take them as they stand, so
/// no entry in the migration chain rewrites them.
void main() {
  late String dataDir;

  setUp(() => dataDir = tempConfig().dataDir);

  File seed(String relative, Object json) =>
      File(p.joinAll([dataDir, ...relative.split("/")]))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));

  test(
    "a tree written before the stamps loads and resolves as it did",
    () async {
      final app = seed("settings.json", {
        "totalContext": 1000000,
        "approveMode": "ask",
        "tone": "kind",
        "modified": {"totalContext": 50, "approveMode": 60, "tone": 70},
      });
      final project = seed("projects/work/project.json", {
        "memory": "on",
        "modified": {"memory": 80},
      });
      final chat = seed("projects/work/chats/c1/meta.json", {
        "model": "m",
        "provider": "test",
        "modified": {"model": 90, "provider": 90},
      });
      final appBefore = app.readAsStringSync();
      final projectBefore = project.readAsStringSync();
      final chatBefore = chat.readAsStringSync();

      await runMigrations(const LocalFileSystem(), dataDir, fresh: false);

      expect(app.readAsStringSync(), appBefore);
      expect(project.readAsStringSync(), projectBefore);
      expect(chat.readAsStringSync(), chatBefore);

      final config = AppConfig.forDirectory(const LocalFileSystem(), dataDir);
      final data = AppData(config, deviceId: "here");
      final repo = SettingsRepo(data);

      expect(
        repo.resolve(
          SettingKeys.totalContext,
          const SettingAddress.app(SettingsOrigin.here),
        ),
        1000000,
      );
      expect(repo.appAt(SettingsOrigin.here).approveMode, ApproveMode.ask);
      expect(repo.appAt(SettingsOrigin.here).tone, Tone.kind);
      expect(
        repo.projectAt(SettingsOrigin.here, project: "work").memory,
        Tristate.on,
      );
      final meta = repo.chatAt(
        SettingsOrigin.here,
        project: "work",
        chat: "c1",
      );
      expect(meta.model, "m");
      expect(meta.provider, "test");

      // A bare number is the time it changed, with no device said to have made
      // the change: the stamped writes that meet it win by their time.
      expect(
        data
            .document(SettingsOrigin.here, DataNamespaces.settings)
            .stampOf("totalContext"),
        const Stamp(at: 50),
      );
      expect(
        data
            .document(
              SettingsOrigin.here,
              DataNamespaces.chatMeta,
              project: "work",
              chat: "c1",
            )
            .stampOf("model"),
        const Stamp(at: 90),
      );
    },
  );

  test("a file with no stamps loads, holding no times", () async {
    seed("settings.json", {"totalContext": 500000});
    seed("projects/work/chats/c1/meta.json", {"model": "m"});

    final config = AppConfig.forDirectory(const LocalFileSystem(), dataDir);
    final data = AppData(config, deviceId: "here");
    final repo = SettingsRepo(data);

    expect(
      repo.resolve(
        SettingKeys.totalContext,
        const SettingAddress.app(SettingsOrigin.here),
      ),
      500000,
    );
    expect(
      repo.chatAt(SettingsOrigin.here, project: "work", chat: "c1").model,
      "m",
    );
    final doc = data.document(SettingsOrigin.here, DataNamespaces.settings);
    expect(doc.stampOf("totalContext"), isNull);
  });
}
