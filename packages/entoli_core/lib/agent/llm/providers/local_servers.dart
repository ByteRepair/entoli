import "dart:convert";

import "package:http/http.dart" as http;

import "../../../model/llm_provider.dart";
import "../../../model/model_info.dart";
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
    return Uri.parse(url.replaceFirst(RegExp(r"/v1/?$"), ""));
  }

  /// What the server's own API says of each model it serves, or null where
  /// it would not say, which leaves them to the OpenAI listing.
  Future<List<ModelInfo>?> describeOwn(http.Client client);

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
      if (own != null) return own;
    }
    return super.describeModels(apiKey, httpClient: httpClient);
  }
}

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
  Future<List<ModelInfo>?> describeOwn(http.Client client) async {
    final tags = await LlmProvider.getJson(
      under(root, "api/tags"),
      headers: const {},
      httpClient: client,
    );
    if (tags["models"] case final List models) {
      final names = [
        for (final m in models)
          if (m is Map && m["model"] is String) m["model"] as String,
      ];
      return Future.wait(names.map((name) => _show(client, name)));
    }
    return null;
  }

  Future<ModelInfo> _show(http.Client client, String name) async {
    try {
      final response = await sendChecked(
        client,
        http.Request("POST", under(root, "api/show"))
          ..headers["content-type"] = "application/json"
          ..body = jsonEncode({"model": name}),
      );
      final json = jsonDecode(await response.stream.bytesToString());
      return json is Map ? ollamaModel(name, json) : describedElsewhere(name);
    } on Exception {
      return describedElsewhere(name);
    }
  }

  /// [show], `/api/show`'s answer for [name]. Its window is the one the
  /// model is set to run with (`num_ctx`), else the most it takes.
  static ModelInfo ollamaModel(String name, Map show) {
    final can = (show["capabilities"] as List? ?? const []).toSet();
    final info = show["model_info"] is Map ? show["model_info"] as Map : {};
    final numCtx = RegExp(
      r"^num_ctx\s+(\d+)",
      multiLine: true,
    ).firstMatch("${show["parameters"] ?? ""}")?.group(1);
    final most = info["${info["general.architecture"]}.context_length"];
    return ModelInfo(
      id: name,
      talks: can.contains("completion"),
      toolCall: can.contains("tools"),
      readsImages: can.contains("vision"),
      reasoning: can.contains("thinking"),
      context: numCtx != null ? int.parse(numCtx) : (most is int ? most : null),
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
  Future<List<ModelInfo>?> describeOwn(http.Client client) async {
    final json = await LlmProvider.getJson(
      under(root, "api/v1/models"),
      headers: const {},
      httpClient: client,
    );
    if (json["models"] case final List models) {
      return [
        for (final m in models)
          if (m is Map && m["key"] is String) lmStudioModel(m),
      ];
    }
    return null;
  }

  /// One of `/api/v1/models`' [model]s. Its window is the one a loaded copy
  /// runs with, else the most it takes.
  static ModelInfo lmStudioModel(Map model) {
    final can = model["capabilities"] is Map
        ? model["capabilities"] as Map
        : const {};
    final loaded = model["loaded_instances"] as List? ?? const [];
    final running = switch (loaded.firstOrNull) {
      {"config": {"context_length": final int n}} => n,
      _ => null,
    };
    final most = model["max_context_length"];
    return ModelInfo(
      id: model["key"] as String,
      name: model["display_name"] as String?,
      talks: model["type"] == "llm",
      toolCall: can["trained_for_tool_use"] == true,
      readsImages: can["vision"] == true,
      reasoning: can["reasoning"] is Map,
      context: running is int ? running : (most is int ? most : null),
    );
  }
}
