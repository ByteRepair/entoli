import "dart:convert";

import "package:flutter/foundation.dart" show ValueNotifier;

import "local_model.dart";
import "llm_provider.dart";
import "model_info.dart";
export "model_info.dart";

/// models.dev (`https://models.dev/api.json`), or the trimmed copy of it the
/// app keeps: the same shape with only the fields [ModelInfo] reads.
///
/// A model is looked up exactly, inside the models.dev provider a configured
/// one is: the same id, or failing that the same base URL. A model several
/// hosts serve differs between them, so a lookup guesses nothing across
/// providers. A provider's own [LlmProviderConfig.customModels] come first,
/// then what its endpoint said of the models it lists ([served]).
class ModelCatalog {
  ModelCatalog._(
    this._providers,
    this._apis, [
    this.fetched,
    this._served = const {},
  ]);

  /// Anything that is not models.dev's shape is skipped entry by entry rather
  /// than failing the catalog.
  factory ModelCatalog.parse(String text) {
    final providers = <String, Map<String, ModelInfo>>{};
    final apis = <String, String>{};
    final json = jsonDecode(text);
    if (json is! Map) return empty;
    for (final MapEntry(key: id, value: provider) in json.entries) {
      if (id is! String || provider is! Map) continue;
      final api = provider["api"];
      if (api is String) apis[_normalUrl(api)] = id;
      final models = provider["models"];
      if (models is! Map) continue;
      providers[id] = {
        for (final MapEntry(key: model, value: info) in models.entries)
          if (model is String && info is Map)
            model: ModelInfo.fromJson(model, info),
      };
    }
    return ModelCatalog._(
      providers,
      apis,
      DateTime.tryParse("${json[fetchedKey] ?? ""}"),
    );
  }

  /// When the copy this was read from came from models.dev. Null before the
  /// cache is read or a fetch lands, when the catalog is empty.
  final DateTime? fetched;

  /// Beside the providers in the cached file: the parse skips a key whose
  /// value is not a provider.
  static const fetchedKey = "_fetched";

  static final empty = ModelCatalog._(const {}, const {});

  /// [fromModelsDev] in place of the catalog in hand, keeping what the
  /// endpoints said, which a fetch knows nothing of.
  static void publish(ModelCatalog fromModelsDev) =>
      notifier.value = fromModelsDev._serving(current._served);

  /// What each configured provider's endpoint says of the models it serves,
  /// by provider id, in place of what was said before: a provider that could
  /// not be asked (null) keeps it, and one no longer configured loses it.
  /// Nothing is published where nothing changed, since a listing is asked
  /// again whenever the catalog changes.
  static void served(Map<String, List<ModelInfo>?> byProvider) {
    final served = {
      for (final MapEntry(key: id, value: models) in byProvider.entries)
        id: ?(models == null
            ? current._served[id]
            : {for (final m in models) m.id: m}),
    };
    String text(Map<String, Map<String, ModelInfo>> s) => jsonEncode({
      for (final MapEntry(key: id, value: models) in s.entries)
        id: {for (final m in models.values) m.id: m.toJson()},
    });
    if (text(served) != text(current._served)) {
      notifier.value = current._serving(served);
    }
  }

  /// What every lookup reads. A notifier because the readers are synchronous
  /// and some have no container to ask — the projection's gate, the context
  /// bar — while the picker redraws when a fetch lands.
  static final notifier = ValueNotifier<ModelCatalog>(empty);
  static ModelCatalog get current => notifier.value;

  final Map<String, Map<String, ModelInfo>> _providers;
  final Map<String, String> _apis;

  /// By configured provider id, then model id.
  final Map<String, Map<String, ModelInfo>> _served;

  ModelCatalog _serving(Map<String, Map<String, ModelInfo>> served) =>
      ModelCatalog._(_providers, _apis, fetched, served);

  /// models.dev's entry for [provider]: its models.dev id, or failing that the
  /// same base URL. Which of them a provider offers is its class's to decide — see
  /// `LlmProvider.models`.
  Map<String, ModelInfo>? entryOf(LlmProviderConfig provider) =>
      _providers[provider.catalogId] ??
      _providers[_apis[_normalUrl(provider.baseUrl)]];

  ModelInfo? lookup(LlmProviderConfig provider, String model) =>
      provider.customModel(model) ??
      _served[provider.id]?[model] ??
      entryOf(provider)?[model];

  /// The first models.dev provider that lists [model], for a server whose
  /// models models.dev knows under no entry of its own: the one guess across
  /// providers.
  ModelInfo? anywhere(String model) =>
      _providers.values.map((models) => models[model]).nonNulls.firstOrNull;

  /// This catalog, as fetched from models.dev at [at].
  ModelCatalog fetchedAt(DateTime at) =>
      ModelCatalog._(_providers, _apis, at, _served);

  /// The same file with only the fields [ModelInfo] reads, for the cache.
  String toJsonText() {
    final apiOf = {for (final e in _apis.entries) e.value: e.key};
    return jsonEncode({
      fetchedKey: ?fetched?.toIso8601String(),
      for (final MapEntry(key: id, value: models) in _providers.entries)
        id: {
          "api": ?apiOf[id],
          "models": {for (final m in models.values) m.id: m.toJson()},
        },
    });
  }

  static String _normalUrl(String url) =>
      url.endsWith("/") ? url.substring(0, url.length - 1) : url;
}

/// What the app knows of [modelId] at [provider]: the on-device models, kept
/// here by hand, then the provider's own and models.dev. Null where nothing is
/// known, which every reader treats as "images pass, the global context guess".
///
/// The Apple on-device model: `SystemLanguageModel.contextSize` reads 8,192
/// on the OS today, and the framework only exposes it from 26.4 on — one
/// constant here is what that is while the reader is the compaction
/// machinery, which cannot wait on a channel round trip. A null model id is
/// the provider's default — the system model.
ModelInfo? modelInfoOf(LlmProviderConfig? provider, String? modelId) {
  if (provider == null) return null;
  if (provider.id == appleProviderId) {
    return modelId == null || modelId == appleModelId
        ? const ModelInfo(id: appleModelId, context: 8192)
        : null;
  }
  return modelId == null
      ? null
      : ModelCatalog.current.lookup(provider, modelId);
}
