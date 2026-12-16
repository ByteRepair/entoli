import "dart:convert";
import "dart:io";

import "package:entoli_core/model/migrations.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

void main() {
  Future<Map<String, dynamic>> migrated(Map<String, dynamic> settings) async {
    final dataDir = tempConfig().dataDir;
    final file = File(p.join(dataDir, "settings.json"))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(settings));
    File(migrationStamp(dataDir)).writeAsStringSync("model-by-model-sync");
    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  }

  test("a voice model saved with no provider is the device's", () async {
    expect(
      await migrated({
        "voiceRecognitionModelId": "whisper-tiny",
        "voiceSpeechModelId": "tts",
        "voiceSpeechProviderId": "openai",
      }),
      {
        "voiceRecognitionModelId": "whisper-tiny",
        "voiceRecognitionProviderId": "on-device",
        "voiceSpeechModelId": "tts",
        "voiceSpeechProviderId": "openai",
      },
    );
  });

  test("a half with nothing picked is left with nothing picked", () async {
    expect(await migrated({"voiceSpeechVoice": "alloy"}), {
      "voiceSpeechVoice": "alloy",
    });
  });

  test("holding a button to talk is now opening muted", () async {
    expect(await migrated({"voicePushToTalk": true}), {
      "voiceTouchToSpeak": true,
    });
  });
}
