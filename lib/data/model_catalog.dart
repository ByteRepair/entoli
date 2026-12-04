import "dart:async";
import "dart:convert";
import "dart:io";

import "package:flutter/foundation.dart"
    show ValueListenable, ValueNotifier, compute;
import "package:http/http.dart" as http;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/model_registry.dart";

final modelsDevUrl = Uri.parse("https://models.dev/api.json");

/// The model catalog: the cached models.dev, fetched again once it is a day
/// old. Where there is no cache the setup screen fetches it.
class ModelCatalogRefresher {
  ModelCatalogRefresher(
    this._config, {
    required this.hasProviders,
    required this.client,
  });

  final AppConfig _config;
  final bool Function() hasProviders;
  final http.Client Function() client;
  final _refreshing = ValueNotifier(false);
  Timer? _timer;
  Future<void>? _loaded;
  Future<bool>? _fetch;
  var _disposed = false;

  /// Whether a fetch is under way.
  ValueListenable<bool> get refreshing => _refreshing;

  /// Whether a catalog is in hand: fetched, or cached for [start] to read.
  bool get hasCatalog =>
      ModelCatalog.current.fetched != null ||
      File(_config.modelsFile).existsSync();

  /// Reads the cache, then keeps the catalog fresh until [dispose].
  Future<void> start() async {
    await (_loaded = _load());
    if (_disposed) return;
    _timer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => unawaited(refreshIfStale()),
    );
    await refreshIfStale();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _refreshing.dispose();
  }

  /// A fetch where the catalog in hand is a day old or was never fetched,
  /// and a provider would read it. The file is 6 MB, so not more often.
  Future<void> refreshIfStale() async {
    final fetched = ModelCatalog.current.fetched;
    final stale =
        fetched == null ||
        DateTime.now().difference(fetched) >= const Duration(days: 1);
    if (stale && hasProviders()) await refresh();
  }

  /// A fresh models.dev now, whatever its age. A second call while one is
  /// under way shares it. False where it could not be had.
  Future<bool> refresh() {
    if (_fetch case final fetch?) return fetch;
    _refreshing.value = true;
    return _fetch = _download().whenComplete(() {
      _fetch = null;
      if (!_disposed) _refreshing.value = false;
    });
  }

  Future<void> _load() async {
    final file = File(_config.modelsFile);
    try {
      if (file.existsSync()) {
        // Off the UI isolate, as the fetch's parse is: the cache is most of it.
        ModelCatalog.notifier.value = await compute(
          ModelCatalog.parse,
          await file.readAsString(),
        );
      }
    } catch (e) {
      logFailure("models", "the cached model catalog would not read", e);
    }
  }

  Future<bool> _download() async {
    // The cache is older than anything fetched, so it must not land after.
    await _loaded;
    final client = this.client();
    try {
      final response = await client
          .get(modelsDevUrl)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        logFailure("models", "models.dev answered ${response.statusCode}");
        return false;
      }
      final catalog = (await compute(
        ModelCatalog.parse,
        response.body,
      )).fetchedAt(DateTime.now());
      ModelCatalog.notifier.value = catalog;
      await _cache(catalog);
      return true;
    } catch (e) {
      logFailure("models", "fetching the model catalog failed", e);
      return false;
    } finally {
      client.close();
    }
  }

  /// The catalog in hand is fresh whether or not this lands.
  Future<void> _cache(ModelCatalog catalog) async {
    try {
      await writeThroughRename(
        _config.fs,
        _config.modelsFile,
        utf8.encode(catalog.toJsonText()),
      );
    } catch (e) {
      logFailure("models", "the model catalog would not cache", e);
    }
  }
}
