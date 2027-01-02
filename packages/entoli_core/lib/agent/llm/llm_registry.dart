import "dart:convert";

import "../../model/default_models.dart";
import "../../model/log.dart";
import "../../model/llm_provider.dart";
import "../../model/model_capability.dart";
import "../../model/model_registry.dart";
import "../../model/models.dart";
import "../../model/provider_usage.dart";
import "hosted_models.dart";
import "llm_client.dart";
import "providers/provider.dart";

/// Turns the configured providers into clients, and answers what they can run;
/// both inputs are read when used since the settings page edits them.
class LlmRegistry {
  LlmRegistry({
    required this.endpoints,
    required this.lookupEnv,
    required this.lookupKey,
    this.cutsUtterances = true,
  });

  final List<LlmProvider> Function() endpoints;

  /// One variable at a time, since a whole environment would be copied on every
  /// lookup of a named key.
  final String? Function(String name) lookupEnv;

  /// The key stored for a provider id, or null for none, in the OS store the
  /// settings page writes; asked before [lookupEnv], so a pasted key wins.
  final String? Function(String providerId) lookupKey;

  /// Whether this platform can cut the microphone into utterances, which a
  /// hosted transcription model needs; see [ModelHost.cutsUtterances].
  final bool cutsUtterances;

  final _clients = LlmClientCache();

  /// [ref] as a [T], where a configured provider serves one, over its cached
  /// client.
  T? resolve<T extends Model>(ModelRef ref) => resolveIn<T>(
    endpoints(),
    ref,
    (provider) => ModelHost(
      client: () => clientOf(provider),
      cutsUtterances: cutsUtterances,
    ),
  );

  LlmProvider? providerFor(String providerId) {
    for (final provider in endpoints()) {
      if (provider.id == providerId) return provider;
    }
    return null;
  }

  /// Null when nothing is configured under that name — the caller says so,
  /// rather than a request failing against a guessed endpoint.
  LlmClient? clientFor(String providerId) {
    final provider = providerFor(providerId);
    return provider == null ? null : clientOf(provider);
  }

  /// For an endpoint already in hand. Callers that have just read the list use
  /// this rather than going back through [providerFor], which would read and
  /// parse `settings.json` all over again.
  LlmClient clientOf(LlmProvider provider) {
    final config = provider.config;
    final key = resolveKeyFor(config);
    // A URL or key edited in settings has to reach the next turn, so a cached
    // client built from the old one is dropped; the on-device endpoint is never
    // rebuilt, since its client is a pool that routes per model, and a CLI's
    // program and environment are its URL.
    return _clients.of(
      config.id,
      _signatureOf(config, key),
      () => provider.client(key),
    );
  }

  String _signatureOf(LlmProviderConfig config, String? key) =>
      "${config.api.name}|${config.baseUrl}|$key|${config.command}|"
      "${jsonEncode(config.env)}";

  /// One order, decided once: the stored key, then the named environment
  /// variable; clients are built from exactly this.
  String? resolveKeyFor(LlmProviderConfig config) {
    final stored = lookupKey(config.id);
    if (stored != null && stored.isNotEmpty) return stored;
    return config.resolveKeyWith(lookupEnv);
  }

  /// Every model the configured endpoints offer, all asked at once; one that
  /// cannot answer contributes nothing, and what it says goes to the catalog.
  Future<List<ModelOption>> models() async {
    final configured = endpoints();
    final (lists, defaults) = await (
      Future.wait(configured.map(_listFrom)),
      Future.wait(configured.map(_defaultsFrom)),
    ).wait;
    // Before the listing's own record, so the one repaint it fires covers both.
    DefaultModelsStore.record({
      for (final (i, provider) in configured.indexed) provider.id: defaults[i],
    });
    ModelCatalog.recordServed({
      for (final (i, provider) in configured.indexed) provider.id: lists[i],
    });
    return [
      for (final (i, provider) in configured.indexed)
        for (final m in lists[i] ?? const <ServerModel>[])
          ModelOption(
            providerId: provider.id,
            modelId: m.id,
            label: "${provider.config.displayName} · ${m.id}",
          ),
    ];
  }

  /// How long any one provider is waited on: an endpoint configured but
  /// unreachable would otherwise hold the model picker for the OS connect
  /// timeout. A provider bounds its own ask under this, so a slow program
  /// still answers with its fallback.
  static const _within = Duration(seconds: 10);

  Future<List<ServerModel>?> _listFrom(LlmProvider provider) =>
      _bounded<List<ServerModel>>(
        provider,
        "listing ${provider.id}'s models",
        (key) => provider.describeModels(key),
      );

  /// Null keeps what the provider answered last time, and the preset's where
  /// it never answered.
  Future<ModelDefaults?> _defaultsFrom(LlmProvider provider) =>
      _bounded<ModelDefaults?>(
        provider,
        "asking ${provider.id}'s default models",
        (key) => provider.askDefaultModels(key),
      );

  /// [ask] bounded at [_within], its failure one line and nothing: a provider
  /// that cannot answer contributes nothing rather than failing the listing.
  Future<T?> _bounded<T>(
    LlmProvider provider,
    String what,
    Future<T> Function(String? key) ask,
  ) async {
    try {
      return await ask(resolveKeyFor(provider.config)).timeout(_within);
    } catch (e) {
      logFailure("llm", "$what failed", e);
      return null;
    }
  }

  /// How much of its allowances [provider] says is spent, asked of the provider
  /// or heard from the replies of the clients its turns ran over; a provider
  /// that will not answer gets a line, since an endpoint that changed shape is
  /// otherwise indistinguishable from one with nothing to report.
  Future<List<ProviderUsage>> usageOf(LlmProvider provider) async {
    final config = provider.config;
    final key = resolveKeyFor(config);
    try {
      final asked = await provider
          .usage(key)
          .timeout(const Duration(seconds: 10));
      if (asked.isNotEmpty) return asked;
    } catch (e) {
      logFailure("llm", "reading ${provider.id}'s usage failed", e);
      return const [];
    }
    final client = _clients.peek(config.id, _signatureOf(config, key));
    return switch (client) {
      final ReportsUsage reports => reports.reportedUsage,
      _ => const [],
    };
  }

  void close() => _clients.close();
}
