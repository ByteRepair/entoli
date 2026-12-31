import "dart:convert";
import "dart:io";

import "package:entoli_core/model/migrations.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

void main() {
  Future<(Map<String, dynamic>?, String)> migrated(
    Map<String, dynamic>? settings,
  ) async {
    final dataDir = tempConfig().dataDir;
    if (settings != null) {
      File(p.join(dataDir, "settings.json"))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(settings));
    }
    File(migrationStamp(dataDir)).writeAsStringSync("byte-repair-skills");
    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);
    final file = File(p.join(dataDir, "settings.json"));
    final stamp = File(migrationStamp(dataDir)).readAsStringSync();
    return (
      file.existsSync()
          ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic>
          : null,
      stamp,
    );
  }

  test("a saved TinyASR pack pick becomes the one model", () async {
    final (json, stamp) = await migrated({
      "voiceRecognitionProviderId": "on-device",
      "voiceRecognitionModelId": "tinyasr-en-ru-uk",
      "voiceLanguage": "uk",
    });
    expect(json, {
      "voiceRecognitionProviderId": "on-device",
      "voiceRecognitionModelId": "tinyasr",
      "voiceLanguage": "uk",
    });
    expect(stamp, "tinyasr-model");
  });

  test(
    "a pick with no provider is the device's, and becomes the model",
    () async {
      final (json, stamp) = await migrated({
        "voiceRecognitionModelId": "tinyasr-ja",
      });
      // A one-language pack pinned its language; the model keeps it.
      expect(json, {
        "voiceRecognitionModelId": "tinyasr",
        "voiceLanguage": "ja",
      });
      expect(stamp, "tinyasr-model");
    },
  );

  test("a multi-language pack with no language left Detect on", () async {
    final (json, stamp) = await migrated({
      "voiceRecognitionModelId": "tinyasr-en-ru-uk",
    });
    expect(json, {"voiceRecognitionModelId": "tinyasr"});
    expect(stamp, "tinyasr-model");
  });

  test("another provider's pick or model is left as it was", () async {
    final (openai, openaiStamp) = await migrated({
      "voiceRecognitionProviderId": "openai",
      "voiceRecognitionModelId": "tinyasr-en-ru-uk",
    });
    expect(openai, {
      "voiceRecognitionProviderId": "openai",
      "voiceRecognitionModelId": "tinyasr-en-ru-uk",
    });
    expect(openaiStamp, "tinyasr-model");

    final (whisper, whisperStamp) = await migrated({
      "voiceRecognitionProviderId": "on-device",
      "voiceRecognitionModelId": "whisper-small",
    });
    expect(whisper, {
      "voiceRecognitionProviderId": "on-device",
      "voiceRecognitionModelId": "whisper-small",
    });
    expect(whisperStamp, "tinyasr-model");
  });

  test("nothing to rewrite is left alone", () async {
    final (json, stamp) = await migrated(null);
    expect(json, isNull);
    expect(stamp, "tinyasr-model");
  });
}
