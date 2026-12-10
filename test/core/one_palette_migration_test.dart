import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/migrations.dart";

import "../harness.dart";

/// 8.10.0: the keys that chose a palette go from the app's settings.
void main() {
  test("the palette keys go and the rest stays", () async {
    final dataDir = tempConfig().dataDir;
    final file = File(p.join(dataDir, "settings.json"))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          "appTheme": "dark",
          "primaryColour": "apple",
          "secondaryColour": "apple",
          "cornerRadius": "medium",
          "systemPalette": true,
        }),
      );

    await runMigrations(
      const LocalFileSystem(),
      dataDir,
      fresh: false,
      chain: migrations.where((m) => m.version == "8.10.0").toList(),
    );

    expect(jsonDecode(file.readAsStringSync()), {"appTheme": "dark"});
  });
}
