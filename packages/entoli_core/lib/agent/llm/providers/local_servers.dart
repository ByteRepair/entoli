import "dart:convert";

import "package:http/http.dart" as http;

import "../../../model/llm_provider.dart";
import "../../../model/model_registry.dart";
import "../http_stream.dart";
import "provider.dart";

/// A model server the user runs on this machine. Nothing there checks a key,
/// so any key is a yes, and models.dev does not know what it serves, so its
/// own list is asked unless another is named.
abstract class LocalServerProvider extends OpenAiCompatibleProvider
    with KeyFree {
  const LocalServerProvider(super.config, [super.terms]);

  @override
  Uri? get modelsUrl => super.modelsUrl ?? under(baseUrl, "models");

  /// The server's own API, beside the OpenAI one at [baseUrl]'s `/v1`.
  Uri get root {
    final url = baseUrl.toString();
    final bare = url.endsWith("/") ? url.substring(0, url.length - 1) : url;
    return Uri.parse(
      bare.endsWith("/v1") ? bare.substring(0, bare.length - 3) : bare,
    );
  }

  /// What the server's own API says of each model it serves, or null where
  /// it would not say, which leaves them to the OpenAI listing.
  Future<List<ServerModel>?> describeOwn(http.Client client);

  /// The server's own description where it gives one, since it knows what it
  /// runs: unless the user named another list to read.
  @override
  Future<List<ModelInfo>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    if (config.modelsEndpoint == null) {
      final own = await LlmProvider.using(httpClient, (client) async {
        try {
          return await describeOwn(client);
        } on Exception {
          return null;
        }
      });
      if (own != null) {
        return [for (final said in own) said.over(describedElsewhere(said.id))];
      }
    }
    return super.describeModels(apiKey, httpClient: httpClient);
  }

  /// models.dev has no entry for what a server on this machine runs, so the
  /// same id anywhere in it is the best there is.
  @override
  ModelInfo describedElsewhere(String id) =>
      ModelCatalog.current.anywhere(id) ?? ModelInfo(id: id);
}

/// What a server says of one of its models, each property null where it says
/// nothing of it.
class ServerModel {
  const ServerModel(
    this.id, {
    this.name,
    this.talks,
    this.toolCall,
    this.readsImages,
    this.reasoning,
    this.context,
  });

  final String id;
  final String? name;
  final bool? talks;
  final bool? toolCall;
  final bool? readsImages;
  final bool? reasoning;
  final int? context;

  /// What it says, and [known] for the rest.
  ModelInfo over(ModelInfo known) => ModelInfo(
    id: id,
    name: name ?? known.name,
    talks: talks ?? known.talks,
    toolCall: toolCall ?? known.toolCall,
    readsImages: readsImages ?? known.readsImages,
    reasoning: reasoning ?? known.reasoning,
    context: context ?? known.context,
    output: known.output,
    readsPdfs: known.readsPdfs,
    makesImages: known.makesImages,
    interleavedField: known.interleavedField,
    transcribes: known.transcribes,
    speaks: known.speaks,
    converses: known.converses,
    inputCost: known.inputCost,
    outputCost: known.outputCost,
  );
}

/// [n] where it is a whole number.
int? _int(Object? n) => n is int ? n : null;

class OllamaProvider extends LocalServerProvider with OllamaCompat {
  const OllamaProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "ollama",
    name: "Ollama (local)",
    api: LlmApi.openai,
    baseUrl: "http://localhost:11434/v1",
    defaultModelId: "glm-5.3-flash",
    defaultLightModelId: "nemotron-3-nano:30b",
  );

  static const _terms = PresetTerms(maker: "Ollama", prompts: PromptUse.local);

  /// `/api/tags` names the models and `/api/show` says what each can do,
  /// asked of every model at once.
  @override
  Future<List<ServerModel>?> describeOwn(http.Client client) async {
    final tags = await LlmProvider.getJson(
      under(root, "api/tags"),
      headers: const {},
      httpClient: client,
    );
    if (tags["models"] case final List models) {
      return Future.wait([
        for (final m in models)
          if (m case {"model": final String name}) _show(client, name),
      ]);
    }
    return null;
  }

  /// [name] as `/api/show` describes it: an Ollama from before 0.6.4 says
  /// nothing of what a model can do.
  Future<ServerModel> _show(http.Client client, String name) async {
    try {
      final response = await sendChecked(
        client,
        http.Request("POST", under(root, "api/show"))
          ..headers["content-type"] = "application/json"
          ..body = jsonEncode({"model": name}),
      ).timeout(const Duration(seconds: 5));
      final json = jsonDecode(await response.stream.bytesToString());
      if (json case {"capabilities": final List can}) {
        return _described(name, can.toSet(), json);
      }
    } on Exception {
      // Nothing said.
    }
    return ServerModel(name);
  }

  /// The window is the one the model is set to run with (`num_ctx`), and
  /// none is known where it is not set: the server's own default is not said.
  static ServerModel _described(String name, Set<Object?> can, Map show) {
    final parameters = show["parameters"] is String
        ? show["parameters"] as String
        : "";
    final numCtx = RegExp(
      r"^num_ctx\s+(\d+)",
      multiLine: true,
    ).firstMatch(parameters)?.group(1);
    return ServerModel(
      name,
      talks: can.contains("completion"),
      toolCall: can.contains("tools"),
      readsImages: can.contains("vision"),
      reasoning: can.contains("thinking"),
      context: numCtx == null ? null : int.parse(numCtx),
    );
  }
}

class LmStudioProvider extends LocalServerProvider {
  const LmStudioProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "lmstudio",
    name: "LM Studio (local)",
    api: LlmApi.openai,
    baseUrl: "http://localhost:1234/v1",
    defaultModelId: "glm-5.3-flash",
    defaultLightModelId: "nemotron-3-nano:30b",
  );

  static const _terms = PresetTerms(
    maker: "LM Studio",
    prompts: PromptUse.local,
  );

  /// `/api/v1/models`, LM Studio 0.4's REST API: an older server has none.
  @override
  Future<List<ServerModel>?> describeOwn(http.Client client) async {
    final json = await LlmProvider.getJson(
      under(root, "api/v1/models"),
      headers: const {},
      httpClient: client,
    );
    if (json["models"] case final List models) {
      return [
        for (final m in models)
          if (m case {"key": final String key}) _described(key, m),
      ];
    }
    return null;
  }

  /// The window is the one a loaded copy runs with, and none is known where
  /// none is loaded: one loaded on demand takes LM Studio's default.
  static ServerModel _described(String key, Map model) {
    final can = model["capabilities"] is Map
        ? model["capabilities"] as Map
        : const {};
    final loaded = model["loaded_instances"] is List
        ? model["loaded_instances"] as List
        : const [];
    return ServerModel(
      key,
      name: model["display_name"] is String
          ? model["display_name"] as String
          : null,
      talks: model["type"] == "llm",
      toolCall: can["trained_for_tool_use"] == true,
      readsImages: can["vision"] == true,
      reasoning: can["reasoning"] is Map,
      context: switch (loaded.firstOrNull) {
        {"config": {"context_length": final Object? n}} => _int(n),
        _ => null,
      },
    );
  }
}
