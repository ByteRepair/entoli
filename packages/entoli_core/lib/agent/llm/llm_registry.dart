import "dart:convert";

import "../../model/log.dart";
import "../../model/llm_provider.dart";
import "../../model/model_capability.dart";
import "../../model/model_registry.dart";
import "../../model/models.dart";
import "../../model/provider_usage.dart";
import "hosted_models.dart";
import "llm_client.dart";
import "providers/provider.dart";

/// Turns the configured providers into clients, and answers what they can run.
/// Both inputs are read when used rather than captured: the settings page
/// edits them, and it does so long after this was built.
///
/// What a provider builds a client *with* is its own business: the on-device
/// server's "may not be answering yet" arrives as a provider class whose
/// client waits, without the registry knowing there is such a thing.
class LlmRegistry {
  LlmRegistry({
    required this.endpoints,
    required this.lookupEnv,
    required this.lookupKey,
    this.cutsUtterances = true,
  });

  final List<LlmProvider> Function() endpoints;

  /// One variable at a time, rather than a whole environment: the only use is
  /// finding a named key, and building a map of the process environment to
  /// answer that copies a hundred entries per lookup.
  final String? Function(String name) lookupEnv;

  /// The key stored for a provider id, or null for none — the store the
  /// settings page writes into, held by the OS where there is one. Asked
  /// before [lookupEnv]: a key pasted here wins over a named one.
  final String? Function(String providerId) lookupKey;

  /// Whether this platform can cut the microphone into utterances, which a
  /// hosted transcription model needs. See [ModelHost.cutsUtterances].
  final bool cutsUtterances;

  final _clients = LlmClientCache();

  /// [ref] as a [T], where a configured provider serves one, run over that
  /// provider's cached client.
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
    // client built from the old one is dropped rather than reused. The
    // on-device endpoint is the one this never rebuilds: its URL is empty and
    // stays empty, because the client behind it is a pool that routes per model
    // and outlives any one server's port.
    // A CLI's program and environment are its URL: an edit to either is a
    // client of a different program.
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
  /// variable. The registry builds clients from exactly this, so an edited
  /// stored key reaching the next turn is the cache signature above, not a
  /// second path.
  String? resolveKeyFor(LlmProviderConfig config) {
    final stored = lookupKey(config.id);
    if (stored != null && stored.isNotEmpty) return stored;
    return config.resolveKeyWith(lookupEnv);
  }

  /// Every model the configured endpoints offer, as each describes them
  /// ([LlmProvider.describeModels]). All asked at once, since one slow host
  /// should not hold up the rest, and one that cannot answer contributes
  /// nothing rather than failing the whole list. What each says of its
  /// models goes to the catalog, which every reader of a model asks.
  Future<List<ModelOption>> models() async {
    final configured = endpoints();
    final lists = await Future.wait(configured.map(_listFrom));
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

  /// Bounded: an endpoint configured but unreachable — a stale localhost, a
  /// host that drops packets — would otherwise hold the model picker for the
  /// whole OS connect timeout. Null where it could not be asked, which keeps
  /// what it said last time.
  Future<List<ServerModel>?> _listFrom(LlmProvider provider) async {
    try {
      return await provider
          .describeModels(resolveKeyFor(provider.config))
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      logFailure("llm", "listing ${provider.id}'s models failed", e);
      return null;
    }
  }

  /// How much of its allowances [provider] says is spent: asked of the
  /// provider with its key, or, where it has nothing to ask, what the client
  /// its turns ran over heard on their replies. No client is built to ask —
  /// one that has run no turn has heard nothing. A provider that will not
  /// answer, or not in time, gets a line, since an endpoint that changed
  /// shape is otherwise indistinguishable from one with nothing to report.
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
