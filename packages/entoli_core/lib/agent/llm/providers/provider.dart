import "dart:convert";

import "package:http/http.dart" as http;

import "../../../model/l10n/translation.dart";
import "../../../model/llm_provider.dart";
import "../../../model/model_capability.dart";
import "../../../model/model_registry.dart";
import "../../../model/provider_usage.dart";
import "../hosted_models.dart";
import "../http_stream.dart";
import "../llm_client.dart";
import "../openai_client.dart";

/// A configured endpoint, and everything about it that differs by who runs it
/// rather than by the wire format it speaks: how a key is checked, which of
/// models.dev's models it offers, what it shows the user. The wire formats
/// are the clients; a provider has one rather than being one, since half of
/// these speak the same protocol.
///
/// Which class a config is read as is `providerOf`'s to decide.
abstract class LlmProvider {
  const LlmProvider(this.config, [this.terms]);

  final LlmProviderConfig config;

  /// What the Add provider list says beside it. Null for an endpoint typed in
  /// by hand.
  final PresetTerms? terms;

  String get id => config.id;
  String get displayName => config.displayName;

  /// The company behind it, which the Add provider page filters by: two
  /// offers of one company (its API and its plan's program) share it. An
  /// endpoint typed in by hand is its own.
  String get maker => terms?.maker ?? displayName;

  /// What the Add provider page filters it by, read off [terms]: none for an
  /// endpoint typed in by hand.
  Set<ProviderTag> get tags {
    final terms = this.terms;
    if (terms == null) return const {};
    final privacy = switch (terms.prompts) {
      PromptUse.local || PromptUse.notTrained => ProviderTag.private,
      // OpenRouter routes to a provider that may train only once the
      // account allows it.
      PromptUse.notTrainedUnlessOptedIn ||
      PromptUse.dependsOnRoute => ProviderTag.optInCollection,
      PromptUse.trainedWhenFree => ProviderTag.optOutCollection,
      PromptUse.unstated => null,
    };
    return {
      ?privacy,
      if (terms.prompts != PromptUse.local) ProviderTag.paid,
      if (terms.freeTier != null) ProviderTag.free,
    };
  }

  Uri get baseUrl => Uri.parse(config.baseUrl);
  Uri? get modelsUrl {
    final url = config.modelsEndpoint;
    return url == null ? null : Uri.parse(url);
  }

  /// False for a server nothing guards, whose key the dialog does not ask for.
  bool get needsKey => true;

  /// Whether this platform can reach it at all.
  bool get supported => true;

  /// Whether a PDF goes to it as a block. Most compatible servers reject the
  /// `file` part outright, so it is off unless the provider is known to take
  /// one.
  bool get takesPdfs => false;

  /// What its Default resolves to for new chats, and for short asks and
  /// background work, which want a lighter one. Null where it has none.
  String? get chatModel => config.defaultModelId;
  String? get lightModel => config.defaultLightModelId;

  /// [chatModel] and [lightModel] as what a role's Default entry resolves to,
  /// named once so the pickers and the backend read the same two rules.
  static String? chatModelOf(LlmProvider provider) => provider.chatModel;
  static String? lightModelOf(LlmProvider provider) => provider.lightModel;

  /// What the Image LLM's Default resolves to. Null where it makes no images.
  String? get imageModel => null;

  /// What voice mode's Defaults resolve to: the model that hears, the one
  /// that speaks, and the one that holds a conversation by itself. Null
  /// where it offers none.
  String? get transcriptionModel => null;
  String? get speechModel => null;
  String? get liveModel => null;

  /// The model that writes speech down as it is said, which dictation uses
  /// over [transcriptionModel]. Null where it has none.
  String? get streamingTranscriptionModel => null;

  /// Its names for the voices its speech models read in and its live models
  /// answer in, the one used unasked first. Empty where it lists none.
  List<String> get speechVoices => const [];
  List<String> get liveVoices => const [];

  /// Models the provider has retired but models.dev still lists, kept out of
  /// the picker. By hand: nothing a provider answers says which they are.
  Set<String> get retiredModels => const {};

  LlmClient client(String? apiKey);

  /// What its errors start with: the user's name for it and its id, which
  /// tells two providers of one service apart.
  String get errorSource =>
      id.isEmpty || id == displayName ? displayName : "$displayName $id";

  /// [error] as this provider's. A provider's no stays an [LlmException], its
  /// retryability kept; anything else stays the bug it was, named.
  Object named(Object error) => switch (error) {
    LlmException(provider: null) => error.from(errorSource),
    LlmException() || ProviderFailure() => error,
    _ => ProviderFailure(errorSource, error),
  };

  /// [client] with every failure [named].
  LlmClient naming(LlmClient client) => _NamedClient(this, client);

  /// [ref] as a chat model over [host]'s client, its failures [named]: what
  /// every chat model a provider serves is.
  HostedChatModel hostedChat(ModelRef ref, ModelInfo info, ModelHost host) =>
      HostedChatModel(ref, info, () => naming(host.client()));

  /// [call], failing with its error [named].
  Future<T> namingFailure<T>(Future<T> call) => call.catchError(
    (Object e, StackTrace trace) => Error.throwWithStackTrace(named(e), trace),
  );

  /// The headers a request to it carries [apiKey] in.
  Map<String, String> authOf(String? apiKey) => OpenAiClient.authOf(apiKey);

  /// The models it serves, each as described as anything can: [modelsUrl]'s
  /// where one is set, as models.dev describes them, else [models].
  Future<List<ModelInfo>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final url = modelsUrl;
    if (url == null) return models(ModelCatalog.current);
    final ids = await LlmProvider.using(
      httpClient,
      (client) => listModelIds(client, url, headers: authOf(apiKey)),
    );
    return [for (final id in ids) describedElsewhere(id)];
  }

  /// [id] as models.dev describes it, with nothing more where it does not.
  ModelInfo describedElsewhere(String id) =>
      ModelCatalog.current.describe(config, id) ?? ModelInfo(id: id);

  /// [ask] over [httpClient], or a client of its own it closes after.
  static Future<T> using<T>(
    http.Client? httpClient,
    Future<T> Function(http.Client client) ask,
  ) async {
    final client = httpClient ?? http.Client();
    try {
      return await ask(client);
    } finally {
      if (httpClient == null) client.close();
    }
  }

  /// Whether the provider accepts [apiKey]. Throws an [LlmException] where it
  /// could not be asked, which is not a no.
  Future<bool> checkKey(String apiKey, {http.Client? httpClient});

  /// How much of each allowance the account behind [apiKey] has spent, where
  /// the provider has somewhere to ask. Nothing for one that does not, which
  /// is most of them; one that says it only on its replies has a client that
  /// [ReportsUsage] instead. Throws where it could not be asked.
  Future<List<ProviderUsage>> usage(
    String? apiKey, {
    http.Client? httpClient,
  }) async => const [];

  /// Every model it offers: its own, then models.dev's entry for it less what
  /// it has retired.
  List<ModelInfo> models(ModelCatalog catalog) {
    final own = {for (final m in config.customModels) m.id: m};
    return [
      ...own.values,
      ...?catalog
          .entryOf(config)
          ?.values
          .where(
            (m) => !own.containsKey(m.id) && !retiredModels.contains(m.id),
          ),
    ];
  }

  /// What the app knows of [modelId] here: [modelInfoOf] — the provider's own
  /// models, then models.dev — unless a class knows of models neither lists.
  /// Null where nothing is known, which is the global context guess.
  ModelInfo? modelInfo(String? modelId) => modelInfoOf(config, modelId);

  /// Whether [modelId], as far as is known of it, holds a turn
  /// ([ModelInfo.holdsTurns]).
  bool holdsTurns(String? modelId) => modelInfo(modelId)?.holdsTurns ?? true;

  /// [id] as each thing it can do here, which is what its API answers: chat,
  /// unless a class says more. One this provider does not describe — a pick
  /// made before the catalog arrived — is taken to be anything the API
  /// answers, since it was picked for that, a chat model calling no tools.
  List<Model> serve(String id, ModelInfo? info, ModelHost host) => [
    if (info?.talks ?? true)
      hostedChat(
        (providerId: this.id, modelId: id),
        info ?? ModelInfo(id: id),
        host,
      ),
  ];

  /// Every model it describes, as what each can do.
  Iterable<Model> offered(ModelCatalog catalog, ModelHost host) => [
    for (final m in models(catalog)) ...serve(m.id, m, host),
  ];

  /// [modelId] as a [T], where this provider serves one.
  T? resolve<T extends Model>(String modelId, ModelHost host) =>
      serve(modelId, modelInfo(modelId), host).whereType<T>().firstOrNull;

  /// [request] sent with the key on it, answered by its status: success is
  /// yes, one of [rejecting] is no. A spent balance or a rate limit is a key
  /// that was accepted. Anything else could not tell.
  static Future<bool> askWith(
    http.BaseRequest request, {
    http.Client? httpClient,
    Set<int> rejecting = const {401, 403},
  }) async {
    final client = httpClient ?? http.Client();
    try {
      final response = await sendOrUnreachable(client, request);
      final status = response.statusCode;
      await response.stream.drain<void>();
      if (status >= 200 && status < 300 || status == 402 || status == 429) {
        return true;
      }
      if (rejecting.contains(status)) return false;
      throw LlmException("Could not check the key", statusCode: status);
    } finally {
      if (httpClient == null) client.close();
    }
  }

  /// The JSON object at [url], asked with [headers]. Throws on anything but
  /// a 200 with an object in it, since a usage endpoint that answers
  /// otherwise has changed under us and saying nothing would hide it.
  static Future<Map<String, dynamic>> getJson(
    Uri url, {
    required Map<String, String> headers,
    http.Client? httpClient,
  }) async {
    final json = jsonDecode(
      await getText(url, headers: headers, httpClient: httpClient),
    );
    if (json is! Map<String, dynamic>) {
      throw LlmException("$url answered something other than an object");
    }
    return json;
  }

  /// The body at [url] as text, asked with [headers]. Throws on anything but
  /// a 200.
  static Future<String> getText(
    Uri url, {
    Map<String, String> headers = const {},
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? http.Client();
    try {
      final response = await sendChecked(
        client,
        http.Request("GET", url)..headers.addAll(headers),
      );
      return await response.stream.bytesToString();
    } finally {
      if (httpClient == null) client.close();
    }
  }
}

/// A provider's client, its failures named as the provider's.
class _NamedClient implements LlmClient, NamesFailures {
  _NamedClient(this.provider, this.inner);

  final LlmProvider provider;
  final LlmClient inner;

  @override
  Object named(Object error) => provider.named(error);

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) => inner
      .stream(
        messages,
        model: model,
        tools: tools,
        temperature: temperature,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
      )
      .handleError(
        (Object e, StackTrace trace) =>
            Error.throwWithStackTrace(named(e), trace),
      );

  @override
  void close() => inner.close();
}

/// [ref] as a [T] from the first of [providers] with its id, the one that
/// shadows any later, made with what [host] gives that provider.
T? resolveIn<T extends Model>(
  Iterable<LlmProvider> providers,
  ModelRef ref,
  ModelHost Function(LlmProvider provider) host,
) {
  final provider = providers.where((p) => p.id == ref.providerId).firstOrNull;
  return provider?.resolve<T>(ref.modelId, host(provider));
}

/// A provider the welcome tour offers by the name of the service, to someone
/// who knows they pay for ChatGPT rather than which API answers for it. Which
/// ones it offers, and in what order, is `welcomeProviders`'.
mixin OfferedByName on LlmProvider {
  /// The service as its user knows it: "ChatGPT", not "Codex CLI".
  String get serviceName;

  /// One line on what connecting it takes.
  Phrase get connectHint;
}

/// A server nothing guards: no key is asked for, and any key is a yes.
mixin KeyFree on LlmProvider {
  @override
  bool get needsKey => false;

  @override
  Future<bool> checkKey(String apiKey, {http.Client? httpClient}) async => true;
}

/// Anything that copied OpenAI's `/chat/completions`, and what an endpoint
/// typed in by hand is read as. The image and audio endpoints are OpenAI's
/// shape too, so they are offered wherever an image or speech model is picked.
class OpenAiCompatibleProvider extends LlmProvider {
  const OpenAiCompatibleProvider(super.config, [super.terms]);

  @override
  OpenAiClient client(String? apiKey) => OpenAiClient(
    baseUrl: baseUrl,
    apiKey: apiKey,
    reasoningFieldOf: replayedReasoningField,
  );

  /// The field [modelId]'s earlier reasoning is sent back to it in, or null
  /// for a request it is not sent on: what models.dev says the model reads.
  /// Only beside [tools], DeepSeek's rule — without them it ignores the field,
  /// so it would be bytes for nothing. `reasoning_details` is OpenRouter's
  /// structured form, a list of blocks rather than the text a reply's
  /// reasoning is kept as, so it is not one. A server whose own field is known
  /// overrides this.
  String? replayedReasoningField(String modelId, {required bool tools}) {
    if (!tools) return null;
    return switch (modelInfo(modelId)?.interleavedField) {
      final field? when field != "reasoning_details" => field,
      _ => null,
    };
  }

  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) {
    final ref = (providerId: this.id, modelId: id);
    final known = info ?? ModelInfo(id: id);
    // The client is built when a model runs, never to say what it is.
    OpenAiClient client() => host.client() as OpenAiClient;
    return [
      ...super.serve(id, info, host),
      if (info?.makesImages ?? true)
        HostedImageModel(
          ref,
          known,
          ({quality}) =>
              (prompt) => namingFailure(
                client().generateImage(prompt, model: id, quality: quality),
              ),
        ),
      if (transcribes(id, info) && host.cutsUtterances)
        HostedTranscriptionModel(
          ref,
          known,
          (wav, {context}) => namingFailure(
            client().transcribe(wav, model: id, context: context),
          ),
        ),
      if (id == streamingTranscriptionModel)
        HostedStreamingTranscriptionModel(
          ref,
          known,
          (devices, {context}) =>
              client().listen(devices, model: id, context: context),
        ),
      if (info?.speaks ?? true)
        HostedSynthesisModel(
          ref,
          known,
          ({voice}) =>
              (text) =>
                  namingFailure(client().speak(text, model: id, voice: voice)),
          voices: speechVoices,
        ),
      // One added by hand is what the user says it is.
      if (config.customModel(id)?.converses ?? converses(id, info))
        HostedSpeechToSpeechModel(
          ref,
          known,
          (devices, {voice}) => client().converse(
            devices,
            model: id,
            transcriber: transcriptionModel,
            voice: voice,
          ),
          voices: liveVoices,
          sampler: switch (speechModel) {
            final model? => (providerId: this.id, modelId: model),
            null => null,
          },
        ),
    ];
  }

  /// Whether [id] answers transcription here: what models.dev says, and for
  /// one it does not describe, yes — it was picked for that. One that streams
  /// takes no recording.
  bool transcribes(String id, ModelInfo? info) =>
      id != streamingTranscriptionModel && (info?.transcribes ?? true);

  /// Whether [id] holds a live conversation here. Not by its description
  /// alone: an audio chat model has the same one, and the call is a surface
  /// few of these serve.
  bool converses(String id, ModelInfo? info) => false;

  /// What the key is asked about: the model list, which most of these keep
  /// behind it.
  String get keyCheckPath => "models";

  /// The statuses that mean the key was refused.
  Set<int> get refusingStatuses => const {401, 403};

  @override
  Future<bool> checkKey(String apiKey, {http.Client? httpClient}) =>
      LlmProvider.askWith(
        http.Request("GET", under(baseUrl, keyCheckPath))
          ..headers.addAll(authOf(apiKey)),
        httpClient: httpClient,
        rejecting: refusingStatuses,
      );
}

/// A one-token reply from the light model, for a provider whose model list is
/// public or not there: a completion is the one thing every one of them keeps
/// behind the key.
/// An Ollama server, local or hosted. Its compat layer reads an assistant's
/// earlier thinking from `reasoning` and drops a field it does not know, so
/// DeepSeek's name would arrive as nothing. Every model: the server puts it in
/// the model's own template, which keeps it or leaves it out as the model was
/// trained to. Only beside tools, where a thinking model reads it between its
/// steps; a request without them is a title or a classifier's, with nothing
/// earlier to replay.
mixin OllamaCompat on OpenAiCompatibleProvider {
  @override
  String? replayedReasoningField(String modelId, {required bool tools}) =>
      tools ? "reasoning" : null;
}

mixin ChecksKeyByCompletion on OpenAiCompatibleProvider {
  @override
  Future<bool> checkKey(String apiKey, {http.Client? httpClient}) {
    final model = lightModel ?? chatModel;
    if (model == null) return super.checkKey(apiKey, httpClient: httpClient);
    return LlmProvider.askWith(
      http.Request("POST", under(baseUrl, "chat/completions"))
        ..headers.addAll({
          ...OpenAiClient.authOf(apiKey),
          "content-type": "application/json",
        })
        ..body = jsonEncode({
          "model": model,
          "max_tokens": 1,
          "messages": [
            {"role": "user", "content": "hi"},
          ],
        }),
      httpClient: httpClient,
    );
  }
}
