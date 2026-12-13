import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/migrations.dart";

import "../harness.dart";

/// 9.10.0: an install with a title model takes it for suggested replies.
void main() {
  Future<Object?> migrated(Map<String, Object> settings) async {
    final dataDir = tempConfig().dataDir;
    final file = File(p.join(dataDir, "settings.json"))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(settings));
    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);
    return jsonDecode(file.readAsStringSync());
  }

  test("the title model is taken for suggestions", () async {
    expect(
      await migrated({"titleProviderId": "anthropic", "titleModelId": "haiku"}),
      {
        "titleProviderId": "anthropic",
        "titleModelId": "haiku",
        "suggestProviderId": "anthropic",
        "suggestModelId": "haiku",
      },
    );
  });

  test("a provider named without a model follows its default", () async {
    expect(await migrated({"titleProviderId": "anthropic"}), {
      "titleProviderId": "anthropic",
      "suggestProviderId": "anthropic",
    });
  });

  test("with titles off, suggestions stay off", () async {
    expect(await migrated({"appTheme": "dark"}), {"appTheme": "dark"});
  });
}
