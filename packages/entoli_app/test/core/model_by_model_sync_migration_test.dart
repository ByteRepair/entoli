import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/migrations.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/settings_merge.dart";

import "../harness.dart";

/// What a pair agreed of a provider's hand-added models was one hash for them
/// all.
void main() {
  test("the next sync after the upgrade keeps both devices' models", () async {
    final dataDir = tempConfig().dataDir;
    final file = File(p.join(dataDir, "sync", "settings", "peer.json"))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          "base": {
            "provider:a": {
              "name": MergeBase.hashOf("Example"),
              "customModels": MergeBase.hashOf(const <String, Object?>{}),
            },
          },
        }),
      );

    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);

    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    SyncedItems holding(String model) => {
      "provider:a": {
        "name": "Example",
        "customModels": {
          model: {"name": model},
        },
      },
    };
    final (:items, replaced: _) = mergeSettings(
      local: holding("local"),
      remote: holding("remote"),
      base: MergeBase.fromJson(json["base"]),
      localWins: true,
      kinds: SettingKeys.mergeKinds,
    );
    expect(items["provider:a"], {
      "name": "Example",
      "customModels": {
        "local": {"name": "local"},
        "remote": {"name": "remote"},
      },
    });
  });
}
