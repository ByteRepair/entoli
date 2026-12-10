import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/migrations.dart";

import "../harness.dart";

/// iOS's move to an arm64 Linux: every CLI provider goes, and a provider is
/// asked for again.
void main() {
  late String dataDir;

  setUp(() {
    dataDir = tempConfig().dataDir;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<AppSettings> migrated(AppSettings before) async {
    final file = File(p.join(dataDir, "settings.json"));
    await file.writeAsString(jsonEncode(before.toJson()));
    await runMigrations(
      const LocalFileSystem(),
      dataDir,
      fresh: false,
      chain: migrations.where((m) => m.version == "arm64-linux").toList(),
    );
    return AppSettings.fromJson(
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
    );
  }

  final clis = [
    for (final kind in LlmApi.values.where((a) => a.isCli))
      LlmProviderConfig(id: kind.name, api: kind, baseUrl: ""),
  ];
  const bare = LlmProviderConfig(
    id: "bare",
    api: LlmApi.openai,
    baseUrl: "http://localhost:1/v1",
  );
  const full = LlmProviderConfig(
    id: "full",
    api: LlmApi.openai,
    baseUrl: "http://localhost:2/v1",
    defaultModelId: "big",
    defaultLightModelId: "small",
  );

  test(
    "what a CLI answered moves to the provider that has a default",
    () async {
      final after = await migrated(
        AppSettings(
          llmProviders: [...clis, bare, full],
          defaultProviderId: "claudeCli",
          defaultModelId: "opus",
          titleProviderId: "codexCli",
          memoryProviderId: "bare",
          memoryModelId: "mine",
        ),
      );

      expect(after.llmProviders.map((p) => p.id), ["bare", "full"]);
      expect(after.providerSet, isFalse);
      expect(after.defaultProviderId, "full");
      expect(after.defaultModelId, isNull);
      expect(after.titleProviderId, "full");
      expect(after.memoryProviderId, "bare");
      expect(after.memoryModelId, "mine");
    },
  );

  test("with none left, what a CLI answered is cleared", () async {
    final after = await migrated(
      AppSettings(
        llmProviders: clis,
        defaultProviderId: "claudeCli",
        defaultModelId: "opus",
      ),
    );

    expect(after.llmProviders, isEmpty);
    expect(after.defaultProviderId, isNull);
    expect(after.defaultModelId, isNull);
  });

  test("the programs kept in the data directory go", () async {
    final programs = Directory(p.join(dataDir, "cli-cache", "claude"))
      ..createSync(recursive: true);

    await migrated(AppSettings());

    expect(programs.existsSync(), isFalse);
  });

  test("another platform keeps its CLIs and is asked nothing", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final after = await migrated(
      AppSettings(llmProviders: clis, defaultProviderId: "claudeCli"),
    );

    expect(after.llmProviders, hasLength(clis.length));
    expect(after.defaultProviderId, "claudeCli");
    expect(after.providerSet, isTrue);
  });

  group("the x86 Linux", () {
    late String cache;

    setUp(() {
      cache = tempDir().path;
      for (final id in ["alpine", "alpine64", "alpine-arm64"]) {
        Directory(p.join(cache, "rootfs", id)).createSync(recursive: true);
      }
    });

    Future<Set<String>> left() async {
      await deleteX86Linux(
        const LocalFileSystem(),
        cache,
        deleteTree: (path) => Directory(path).delete(recursive: true),
      );
      return {
        for (final dir in Directory(p.join(cache, "rootfs")).listSync())
          p.basename(dir.path),
      };
    }

    test("is deleted, the arm64 one kept", () async {
      expect(await left(), {"alpine-arm64"});
    });

    test("is Android's own there, and kept", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await left(), {"alpine", "alpine64", "alpine-arm64"});
    });
  });
}
