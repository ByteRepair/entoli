import "dart:io";

import "package:agent_chat/data/model_catalog.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../harness.dart";

void main() {
  late int requests;
  late int status;

  late AppConfig config;

  ModelCatalogRefresher refresher({bool hasProviders = true}) {
    final r = ModelCatalogRefresher(
      config,
      hasProviders: () => hasProviders,
      client: () => MockClient((_) async {
        requests++;
        return http.Response('{"acme":{"models":{}}}', status);
      }),
    );
    addTearDown(r.dispose);
    return r;
  }

  setUp(() {
    config = tempConfig();
    requests = 0;
    status = 200;
    ModelCatalog.notifier.value = ModelCatalog.empty;
  });

  test("refresh fetches whatever the catalog's age, and caches it", () async {
    final r = refresher(hasProviders: false);
    ModelCatalog.notifier.value = ModelCatalog.empty.fetchedAt(DateTime.now());

    expect(await r.refresh(), isTrue);

    expect(requests, 1);
    expect(ModelCatalog.current.fetched, isNotNull);
    expect(File(config.modelsFile).existsSync(), isTrue);
  });

  test("two refreshes at once are one fetch", () async {
    final r = refresher();

    await Future.wait([r.refresh(), r.refresh()]);

    expect(requests, 1);
  });

  test("the automatic one waits for staleness and a provider", () async {
    await refresher(hasProviders: false).refreshIfStale();
    expect(requests, 0);

    final r = refresher();
    ModelCatalog.notifier.value = ModelCatalog.empty.fetchedAt(DateTime.now());
    await r.refreshIfStale();
    expect(requests, 0);

    ModelCatalog.notifier.value = ModelCatalog.empty.fetchedAt(
      DateTime.now().subtract(const Duration(days: 2)),
    );
    await r.refreshIfStale();
    expect(requests, 1);
  });

  test("a failed fetch says so and keeps the catalog in hand", () async {
    final r = refresher();
    status = 503;

    expect(await r.refresh(), isFalse);
    expect(ModelCatalog.current.fetched, isNull);
    expect(r.refreshing.value, isFalse);
  });

  test("start reads the cache a fetch wrote", () async {
    File(config.modelsFile)
      ..createSync(recursive: true)
      ..writeAsStringSync(
        ModelCatalog.empty.fetchedAt(DateTime(2026)).toJsonText(),
      );
    await refresher(hasProviders: false).start();

    expect(requests, 0);

    expect(ModelCatalog.current.fetched, DateTime(2026));
  });
}
