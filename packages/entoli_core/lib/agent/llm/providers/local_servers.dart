import "dart:convert";

import "package:http/http.dart" as http;

import "../../../model/llm_provider.dart";
import "../../../model/provider_logo.dart";
import "../../../model/server_model.dart";
import "../http_stream.dart";
import "provider.dart";

/// A model server the user runs on this machine: any key passes, and its own
/// list is asked unless another is named.
abstract class LocalServerProvider extends OpenAiCompatibleProvider
    with KeyFree {
  const LocalServerProvider(super.config, [super.terms]);

  @override
  Uri? get modelsUrl => super.modelsUrl ?? under(baseUrl, "models");

  /// The server's own API, beside the OpenAI one at [baseUrl]'s `/v1`.
  Uri get nativeApi =>
      baseUrl.replace(path: baseUrl.path.replaceFirst(RegExp(r"/v1/?$"), ""));

  /// What the server's own API says of each model it serves, asked with
  /// [headers], or null where it would not say, which leaves them to the
  /// OpenAI listing.
  Future<List<ServerModel>?> describeOwn(
    http.Client client,
    Map<String, String> headers,
  );

  /// The server's own description where it gives one, since it knows what it
  /// runs: unless the user named another list to read.
  @override
  Future<List<ServerModel>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final own = config.modelsEndpoint == null
        ? await LlmProvider.withClient(
            httpClient,
            (client) => describeOwn(client, authOf(apiKey)),
          ).onError<Object>((_, _) => null)
        : null;
    return own ?? await super.describeModels(apiKey, httpClient: httpClient);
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
    // Small enough for a laptop.
    defaultModelId: "gemma4:12b",
    defaultLightModelId: "gemma4:e2b",
  );

  static const _terms = PresetTerms(maker: "Ollama", prompts: PromptUse.local);

  @override
  ProviderLogo get logo => ProviderLogo.ollama;

  /// `/api/tags` names the models and `/api/show` says what each can do,
  /// asked of every model at once.
  @override
  Future<List<ServerModel>?> describeOwn(
    http.Client client,
    Map<String, String> headers,
  ) async {
    final tags = await LlmProvider.getJson(
      under(nativeApi, "api/tags"),
      headers: headers,
      httpClient: client,
    );
    if (tags["models"] case final List models) {
      return Future.wait([
        for (final m in models)
          if (m case {"model": final String name}) _show(client, name, headers),
      ]);
    }
    return null;
  }

  /// [name] as `/api/show` describes it: an Ollama from before 0.6.4 says
  /// nothing of what a model can do.
  Future<ServerModel> _show(
    http.Client client,
    String name,
    Map<String, String> headers,
  ) async {
    try {
      final response = await sendChecked(
        client,
        http.Request("POST", under(nativeApi, "api/show"))
          ..headers.addAll({...headers, "content-type": "application/json"})
          ..body = jsonEncode({"model": name}),
      ).timeout(const Duration(seconds: 5));
      final json = jsonDecode(await response.stream.bytesToString());
      if (json case {"capabilities": List _} && final Map show) {
        return _described(name, show);
      }
    } on Exception {
      // Says nothing, below.
    }
    return ServerModel(name);
  }

  /// The window is the one the model is set to run with (`num_ctx`), and
  /// none is known where it is not set: the server's own default is not said.
  static ServerModel _described(String name, Map show) {
    final can = (show["capabilities"] as List).toSet();
    final numCtx = switch (show) {
      {"parameters": final String parameters} => RegExp(
        r"^num_ctx\s+(\d+)",
        multiLine: true,
      ).firstMatch(parameters)?.group(1),
      _ => null,
    };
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
    // Ollama's models, by LM Studio's keys.
    defaultModelId: "google/gemma-4-12b",
    defaultLightModelId: "google/gemma-4-e2b",
  );

  static const _terms = PresetTerms(
    maker: "LM Studio",
    prompts: PromptUse.local,
  );

  @override
  ProviderLogo get logo => ProviderLogo.lmStudio;

  /// `/api/v1/models`, LM Studio 0.4's REST API: an older server has none.
  @override
  Future<List<ServerModel>?> describeOwn(
    http.Client client,
    Map<String, String> headers,
  ) async {
    final json = await LlmProvider.getJson(
      under(nativeApi, "api/v1/models"),
      headers: headers,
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
    final can = switch (model) {
      {"capabilities": final Map can} => can,
      _ => const {},
    };
    return ServerModel(
      key,
      name: switch (model) {
        {"display_name": final String name} => name,
        _ => null,
      },
      talks: model["type"] == "llm",
      toolCall: can["trained_for_tool_use"] == true,
      readsImages: can["vision"] == true,
      reasoning: can["reasoning"] is Map,
      context: switch (model) {
        {
          "loaded_instances": [
            {"config": {"context_length": final int n}},
            ...,
          ],
        } =>
          n,
        _ => null,
      },
    );
  }
}
