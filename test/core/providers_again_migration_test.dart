import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/migrations.dart";

import "../harness.dart";

/// 9.5.0: every CLI provider goes, and a provider is asked for again.
void main() {
  late String dataDir;
  late File file;

  setUp(() {
    dataDir = tempConfig().dataDir;
    file = File(p.join(dataDir, "settings.json"));
  });

  Future<AppSettings> migrated(AppSettings before) async {
    await file.writeAsString(
      jsonEncode({...before.toJson(), "providerSet": true}),
    );
    await runMigrations(
      const LocalFileSystem(),
      dataDir,
      fresh: false,
      chain: migrations.where((m) => m.version == "9.5.0").toList(),
    );
    return AppSettings.fromJson(
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
    );
  }

  const api = LlmProviderConfig(
    id: "mistral",
    api: LlmApi.openai,
    baseUrl: "https://api.mistral.ai/v1",
  );

  test("every CLI goes with the roles it held, and nothing else", () async {
    final clis = [
      for (final kind in LlmApi.values.where((a) => a.isCli))
        LlmProviderConfig(id: kind.name, api: kind, baseUrl: ""),
    ];
    final after = await migrated(
      AppSettings(
        licenceAccepted: true,
        llmProviders: [...clis, api],
        defaultProviderId: "claudeCli",
        defaultModelId: "opus",
        titleProviderId: "mistral",
        titleModelId: "small",
      ),
    );

    expect(after.llmProviders.map((p) => p.id), ["mistral"]);
    expect(after.defaultProviderId, isNull);
    expect(after.defaultModelId, isNull);
    expect(after.titleProviderId, "mistral");
    expect(after.titleModelId, "small");
    expect(after.licenceAccepted, isTrue);
  });

  test("a provider is asked for even where no CLI was set up", () async {
    final after = await migrated(
      AppSettings(llmProviders: [api], defaultProviderId: "mistral"),
    );

    expect(after.providerSet, isFalse);
    expect(after.defaultProviderId, "mistral");
  });

  test("the programs kept in the data directory go", () async {
    final program = File(
      p.join(dataDir, "cli-cache", "claude", "bin", "claude"),
    )..createSync(recursive: true);

    await migrated(AppSettings());

    expect(program.existsSync(), isFalse);
    expect(Directory(dataDir).existsSync(), isTrue);
  });
}
