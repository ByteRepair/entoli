import "dart:convert";
import "dart:io";

import "package:entoli_core/model/migrations.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

/// automatic-models: nothing stored was Off, and is Automatic now.
void main() {
  Future<Map<String, dynamic>> migrated(Map<String, Object> settings) async {
    final dataDir = tempConfig().dataDir;
    File(migrationStamp(dataDir)).writeAsStringSync("voice-on-device");
    final file = File(p.join(dataDir, "settings.json"))
      ..writeAsStringSync(jsonEncode(settings));
    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  }

  Map<String, Object> provider(String baseUrl) => {
    "id": "p",
    "api": "openai",
    "baseUrl": baseUrl,
    "defaultLightModelId": "small",
  };

  test("what was off stays off, and what was picked stays picked", () async {
    final json = await migrated({
      "llmProviders": [provider("https://api.openai.com/v1")],
      "titleProviderId": "p",
      "classifierProviderId": "p",
      "classifierModelId": "x",
    });
    expect(json..remove("llmProviders"), {
      "titleProviderId": "p",
      "classifierProviderId": "p",
      "classifierModelId": "x",
      "suggestProviderId": "off",
      "memoryProviderId": "off",
      "imageProviderId": "off",
    });
  });

  test("what no provider could answer is Automatic", () async {
    final json = await migrated({
      "llmProviders": [provider("https://api.anthropic.com/v1")],
    });
    expect(json["imageProviderId"], isNull);
    expect(json["defaultProviderId"], isNull);

    expect(await migrated({"appTheme": "dark"}), {"appTheme": "dark"});
  });
}
