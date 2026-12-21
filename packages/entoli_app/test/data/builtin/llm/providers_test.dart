import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:entoli_core/agent/llm/gemini_client.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/agent/llm/openai_client.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/voice.dart";

void main() {
  group("a speech-to-speech model", () {
    const speech = ModelInfo(id: "m", converses: true);

    test("is OpenAI's only where it is a realtime one", () {
      final openai = providerOf(OpenAiProvider.preset) as OpenAiProvider;
      expect(openai.converses("gpt-realtime", speech), isTrue);
      // The same modalities, over chat completions.
      expect(openai.converses("gpt-audio", speech), isFalse);
    });

    test("is Google's only where it is a Live one", () {
      final google = providerOf(GoogleProvider.preset) as GoogleProvider;
      expect(google.converses("gemini-3.1-flash-live-preview", speech), isTrue);
      expect(google.converses("gemini-flash-latest", speech), isFalse);
    });

    test("is not an audio chat model, which takes no call", () {
      for (final preset in [GoogleProvider.preset, OpenRouterProvider.preset]) {
        final provider = providerOf(preset) as OpenAiCompatibleProvider;
        expect(provider.converses("gpt-audio", speech), isFalse);
      }
    });

    test("is any added by hand as one, whatever its name", () {
      const mine = ModelInfo(id: "my-voice", converses: true, talks: false);
      final provider = providerOf(
        OpenRouterProvider.preset.copyWith(id: "p", customModels: const [mine]),
      );
      final served = resolveIn<SpeechToSpeechModel>(
        [provider],
        (providerId: "p", modelId: "my-voice"),
        (_) => ModelHost.resolving(),
      );
      expect(served, isNotNull);
    });
  });

  group("what a provider suggests for voice", () {
    T? served<T extends Model>(LlmProviderConfig preset, String? id) =>
        id == null
        ? null
        : resolveIn<T>(
            [providerOf(preset.copyWith(id: "p"))],
            (providerId: "p", modelId: id),
            (_) => ModelHost.resolving(),
          );

    test("is a model it serves as that kind", () {
      final openai = providerOf(OpenAiProvider.preset);
      final google = providerOf(GoogleProvider.preset);
      expect(
        served<SpeechToSpeechModel>(OpenAiProvider.preset, openai.liveModel),
        isNotNull,
      );
      expect(
        served<TranscriptionModel>(
          OpenAiProvider.preset,
          openai.transcriptionModel,
        ),
        isNotNull,
      );
      expect(
        served<SpeechToSpeechModel>(GoogleProvider.preset, google.liveModel),
        isNotNull,
      );
      expect(
        served<SynthesisModel>(GoogleProvider.preset, google.speechModel),
        isNotNull,
      );
      expect(
        served<TranscriptionModel>(
          GoogleProvider.preset,
          google.transcriptionModel,
        ),
        isNotNull,
      );
      for (final preset in [
        OpenAiProvider.preset,
        GoogleProvider.preset,
        MistralProvider.preset,
      ]) {
        final streams = providerOf(preset).streamingTranscriptionModel;
        expect(served<StreamingTranscriptionModel>(preset, streams), isNotNull);
        expect(served<TranscriptionModel>(preset, streams), isNull);
      }
      // Nothing is suggested where nothing is offered.
      expect(providerOf(OpenRouterProvider.preset).liveModel, isNull);
      expect(providerOf(OpenRouterProvider.preset).speechModel, isNull);
    });

    test("a model's voices are its provider's, the first used unasked", () {
      final speech = served<SynthesisModel>(
        GoogleProvider.preset,
        "gemini-3.8-flash-lite-tts",
      )!;
      expect(speech.voices.first, "Kore");
      expect(voiceAmong(speech.voices, null), "Kore");
      expect(voiceAmong(speech.voices, "Puck"), "Puck");
      // A voice picked for another provider's model is nobody here.
      expect(voiceAmong(speech.voices, "alloy"), "Kore");
      // Where none are listed, what was typed is what is sent.
      expect(voiceAmong(const [], "narrator"), "narrator");
      expect(voiceAmong(const [], null), isNull);
    });
  });

  group("providerOf", () {
    test("reads a renamed entry by its host", () {
      final provider = providerOf(GoogleProvider.preset.copyWith(id: "gemini"));
      expect(provider, isA<GoogleProvider>());
      expect(provider.client(null), isA<GeminiClient>());
    });

    // An entry added before the preset's default changed still names the old.
    test("takes the preset's default models over the entry's", () {
      final stale = OllamaCloudProvider.preset.copyWith(
        id: "ollama",
        defaultLightModelId: "nemotron-3-nano:30b",
      );
      final config = withPresetDefaults(stale);
      expect(
        config.defaultLightModelId,
        OllamaCloudProvider.preset.defaultLightModelId,
      );
      expect(config.id, "ollama");

      const custom = LlmProviderConfig(
        id: "vllm",
        api: LlmApi.openai,
        baseUrl: "http://gpu.local:8000/v1",
        defaultModelId: "mine",
      );
      expect(withPresetDefaults(custom).defaultModelId, "mine");
    });

    test("reads an endpoint typed in by hand by its wire format", () {
      const custom = LlmProviderConfig(
        id: "vllm",
        api: LlmApi.openai,
        baseUrl: "http://gpu.local:8000/v1",
      );
      expect(providerOf(custom).runtimeType, OpenAiCompatibleProvider);
      expect(providerOf(custom).client(null), isNot(isA<ReportsUsage>()));
      expect(
        providerOf(custom.copyWith(api: LlmApi.anthropic)).runtimeType,
        AnthropicCompatibleProvider,
      );
    });

    test("OpenAI and Groq keep what their replies say of their limits", () {
      final provider = providerOf(OpenAiProvider.preset);
      expect(provider, isA<OpenAiProvider>());
      expect(provider.client(null), isA<ReportsUsage>());
      expect(const GroqProvider().client(null), isA<ReportsUsage>());
    });

    test("every preset is read back as itself", () {
      for (final preset in llmProviderPresets) {
        expect(
          providerOf(preset.config).runtimeType,
          preset.runtimeType,
          reason: preset.id,
        );
      }
    });
  });

  group("replayed reasoning", () {
    const deepseek = LlmProviderConfig(
      id: "deepseek",
      catalogId: "deepseek",
      api: LlmApi.openai,
      baseUrl: "https://api.deepseek.com",
    );

    setUp(() {
      ModelCatalog.notifier.value = ModelCatalog.parse(
        jsonEncode({
          "deepseek": {
            "models": {
              "deepseek-v4-pro": {
                "reasoning": true,
                "interleaved": {"field": "reasoning_content"},
              },
              "deepseek-chat": {"reasoning": false},
            },
          },
          "openrouter": {
            "models": {
              "some/thinker": {
                "interleaved": {"field": "reasoning_details"},
              },
            },
          },
          "openai": {
            "models": {
              "gpt-a": {"reasoning": true},
            },
          },
        }),
      );
    });
    tearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);

    String? fieldOf(LlmProvider provider, String model, {bool tools = true}) =>
        (provider.client(null) as OpenAiClient).reasoningFieldOf?.call(
          model,
          tools: tools,
        );

    test("goes in the field models.dev names for the model", () {
      final provider = providerOf(deepseek);
      expect(fieldOf(provider, "deepseek-v4-pro"), "reasoning_content");
      expect(fieldOf(provider, "deepseek-chat"), isNull);
      expect(fieldOf(provider, "unlisted"), isNull);
      // DeepSeek ignores it on a request without tools.
      expect(fieldOf(provider, "deepseek-v4-pro", tools: false), isNull);
    });

    test("survives the catalog's cache, which is written through toJson", () {
      final cached = ModelCatalog.parse(ModelCatalog.current.toJsonText());
      expect(
        cached.lookup(deepseek, "deepseek-v4-pro")?.interleavedField,
        "reasoning_content",
      );
    });

    test("is never OpenRouter's structured reasoning_details", () {
      expect(
        fieldOf(providerOf(OpenRouterProvider.preset), "some/thinker"),
        isNull,
      );
    });

    test("ollama, local and hosted, reads it as its own reasoning", () {
      expect(fieldOf(const OllamaProvider(), "deepseek-v4-pro"), "reasoning");
      expect(
        fieldOf(const OllamaCloudProvider(), "deepseek-v4-pro"),
        "reasoning",
      );
      expect(
        fieldOf(const OllamaProvider(), "deepseek-v4-pro", tools: false),
        isNull,
      );
    });

    test("OpenAI is sent none", () {
      expect(
        (const OpenAiProvider().client(null) as OpenAiClient).reasoningFieldOf,
        isNull,
      );
    });
  });

  group("serve", () {
    final host = ModelHost.resolving();
    List<Type> kinds(List<Model> models) => [
      for (final m in models)
        switch (m) {
          ChatModel() => ChatModel,
          ImageModel() => ImageModel,
          TranscriptionModel() => TranscriptionModel,
          SynthesisModel() => SynthesisModel,
          _ => Model,
        },
    ];

    test("a described model is what its description says", () {
      final tts = ModelInfo.fromJson("tts-1", {
        "modalities": {
          "input": ["text"],
          "output": ["audio"],
        },
      });
      expect(kinds(const OpenAiProvider().serve("tts-1", tts, host)), [
        SynthesisModel,
      ]);
      final chat = ModelInfo.fromJson("gpt-5", {
        "modalities": {
          "input": ["text", "image"],
          "output": ["text"],
        },
      });
      expect(kinds(const OpenAiProvider().serve("gpt-5", chat, host)), [
        ChatModel,
      ]);
    });

    test("one it does not describe is anything its API answers", () {
      expect(kinds(const OpenAiProvider().serve("whisper-1", null, host)), [
        ChatModel,
        ImageModel,
        TranscriptionModel,
        SynthesisModel,
      ]);
      expect(kinds(const AnthropicProvider().serve("any", null, host)), [
        ChatModel,
      ]);
    });

    test("nothing hears through a provider where nothing cuts utterances", () {
      final models = const OpenAiProvider().serve(
        "whisper-1",
        null,
        ModelHost.resolving(cutsUtterances: false),
      );
      expect(models.whereType<TranscriptionModel>(), isEmpty);
    });

    test("Google hears through its text models, and through nothing Live", () {
      ModelInfo info(String id, List<String> input, List<String> output) =>
          ModelInfo.fromJson(id, {
            "modalities": {"input": input, "output": output},
          });
      final google = GoogleProvider();
      expect(
        kinds(
          google.serve(
            "gemini-3.8-flash",
            info("gemini-3.8-flash", ["text", "image"], ["text"]),
            host,
          ),
        ),
        [ChatModel, TranscriptionModel],
      );
      expect(
        kinds(
          google.serve(
            "gemini-3.5-live-translate-preview",
            info("gemini-3.5-live-translate-preview", ["audio"], ["text"]),
            host,
          ),
        ),
        isEmpty,
      );
      expect(
        kinds(
          google.serve(
            "gemini-2.5-flash-preview-tts",
            info("gemini-2.5-flash-preview-tts", ["text"], ["audio"]),
            host,
          ),
        ),
        [SynthesisModel],
      );
      expect(
        kinds(
          google.serve(
            "gemini-embedding-001",
            info("gemini-embedding-001", ["text"], ["text"]),
            host,
          ),
        ),
        [ChatModel],
      );
      expect(
        google
            .serve(
              "gemini-3.8-flash",
              null,
              ModelHost.resolving(cutsUtterances: false),
            )
            .whereType<TranscriptionModel>(),
        isEmpty,
      );
    });

    test("resolves a pick to the kind asked for, with the pick's ref", () {
      final model = OpenAiProvider(
        OpenAiProvider.preset.copyWith(id: "mine"),
      ).resolve<SynthesisModel>("tts-1", host);
      expect(model?.ref, (providerId: "mine", modelId: "tts-1"));
      expect(model?.speaking(voice: "alloy"), isA<SpeakThrough>());
    });
  });

  group("checkKey", () {
    late List<http.Request> requests;

    http.Client answering(int status) => MockClient((request) async {
      requests.add(request);
      return http.Response("{}", status);
    });

    setUp(() => requests = []);

    test("a key the provider accepts is a yes, and is the one sent", () async {
      expect(
        await const OpenAiProvider().checkKey(
          "sk-1",
          httpClient: answering(200),
        ),
        isTrue,
      );
      expect(
        requests.single.url.toString(),
        "https://api.openai.com/v1/models",
      );
      expect(requests.single.headers["authorization"], "Bearer sk-1");
    });

    test("a refused key is a no", () async {
      expect(
        await const OpenAiProvider().checkKey(
          "sk-1",
          httpClient: answering(401),
        ),
        isFalse,
      );
    });

    test("a spent balance is a key that was accepted", () async {
      expect(
        await const OpenAiProvider().checkKey(
          "sk-1",
          httpClient: answering(402),
        ),
        isTrue,
      );
    });

    test("a server error is not a no", () {
      expect(
        const OpenAiProvider().checkKey("sk-1", httpClient: answering(500)),
        throwsA(isA<LlmException>()),
      );
    });

    test("Anthropic is asked with its own header", () async {
      await const AnthropicProvider().checkKey(
        "sk-ant",
        httpClient: answering(200),
      );
      expect(requests.single.headers["x-api-key"], "sk-ant");
      expect(requests.single.headers.containsKey("anthropic-version"), isTrue);
    });

    test("Google's 400 is a refused key", () async {
      expect(
        await GoogleProvider().checkKey("k", httpClient: answering(400)),
        isFalse,
      );
    });

    test(
      "OpenRouter asks about the key, its model list being public",
      () async {
        await const OpenRouterProvider().checkKey(
          "k",
          httpClient: answering(200),
        );
        expect(requests.single.url.path, "/api/v1/key");
      },
    );

    test("Z.ai asks for one token from its light model", () async {
      await ZaiProvider().checkKey("k", httpClient: answering(200));
      expect(requests.single.url.path, endsWith("/chat/completions"));
      expect(
        requests.single.body,
        contains(ZaiProvider.preset.defaultLightModelId!),
      );
    });

    test("a local server asks nothing", () async {
      expect(
        await const OllamaProvider().checkKey("", httpClient: answering(500)),
        isTrue,
      );
      expect(requests, isEmpty);
    });
  });

  group("describeModels", () {
    late List<http.Request> requests;

    /// What [provider] lists, as the app knows each model once the listing
    /// is recorded.
    Future<List<ModelInfo>> described(
      LlmProvider provider,
      http.Client client, [
      String? key,
    ]) async {
      final said = await provider.describeModels(key, httpClient: client);
      ModelCatalog.recordServed({provider.id: said});
      addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
      return [
        for (final m in said) provider.modelInfo(m.id) ?? ModelInfo(id: m.id),
      ];
    }

    /// models.dev, describing [models] under a provider of its own.
    void knownElsewhere(Map<String, Object> models) {
      ModelCatalog.notifier.value = ModelCatalog.parse(
        jsonEncode({
          "somewhere": {"models": models},
        }),
      );
      addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
    }

    http.Client listing(List<String> ids) => MockClient((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({
          "data": [
            for (final id in ids) {"id": id},
          ],
        }),
        200,
      );
    });

    setUp(() => requests = []);

    test(
      "a provider with no models endpoint lists models.dev's, asking nothing",
      () async {
        ModelCatalog.notifier.value = ModelCatalog.parse(
          jsonEncode({
            "openai": {
              "models": {
                "gpt-a": {"tool_call": true},
              },
            },
          }),
        );
        addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);

        final models = await described(
          const OpenAiProvider(),
          listing(["x"]),
          "k",
        );
        expect(models.single.id, "gpt-a");
        expect(models.single.toolCall, isTrue);
        expect(requests, isEmpty);
      },
    );

    test("a models endpoint is asked with the provider's own header", () async {
      final provider = AnthropicProvider(
        AnthropicProvider.preset.copyWith(
          modelsEndpoint: "https://gateway.test/v1/models",
        ),
      );

      final models = await described(provider, listing(["claude-a"]), "sk-ant");
      expect(models.single.id, "claude-a");
      expect(requests.single.url.toString(), "https://gateway.test/v1/models");
      expect(requests.single.headers["x-api-key"], "sk-ant");
    });

    test("a local server lists its own unless another is named", () async {
      await described(const OllamaProvider(), listing(["qwen3"]));
      expect(requests.last.url.toString(), "http://localhost:11434/v1/models");
    });

    test("a listed model nothing nearer describes is models.dev's", () async {
      knownElsewhere({
        "qwen3": {"tool_call": true},
      });

      final models = await described(
        const LmStudioProvider(),
        listing(["qwen3", "mystery"]),
      );
      expect(
        [for (final m in models) (m.id, m.toolCall)],
        [("qwen3", true), ("mystery", false)],
      );
    });

    test("Ollama says what each model it has can do", () async {
      final client = MockClient((request) async {
        requests.add(request);
        return switch (request.url.path) {
          "/api/tags" => http.Response(
            jsonEncode({
              "models": [
                {"model": "qwen3:8b"},
                {"model": "nomic-embed-text"},
              ],
            }),
            200,
          ),
          "/api/show" when jsonDecode(request.body)["model"] == "qwen3:8b" =>
            http.Response(
              jsonEncode({
                "capabilities": ["completion", "tools", "thinking"],
                "parameters": "temperature 0.6\nnum_ctx 32768",
                "model_info": {
                  "general.architecture": "qwen3",
                  "qwen3.context_length": 40960,
                },
              }),
              200,
            ),
          "/api/show" => http.Response(
            jsonEncode({
              "capabilities": ["embedding"],
              "model_info": {
                "general.architecture": "nomic-bert",
                "nomic-bert.context_length": 2048,
              },
            }),
            200,
          ),
          _ => http.Response("", 404),
        };
      });

      final models = await described(const OllamaProvider(), client);
      final qwen = models.first;
      expect(qwen.id, "qwen3:8b");
      expect(qwen.toolCall, isTrue);
      expect(qwen.reasoning, isTrue);
      expect(qwen.readsImages, isFalse);
      // What the model is set to run with, not the most it takes.
      expect(qwen.context, 32768);
      expect(models.last.talks, isFalse);
      // Nothing set, so the server's own default, which it does not say.
      expect(models.last.context, isNull);
      expect(requests.map((r) => r.url.path), isNot(contains("/v1/models")));
    });

    test(
      "an Ollama that says nothing of what a model can do is models.dev's",
      () async {
        ModelCatalog.notifier.value = ModelCatalog.parse(
          jsonEncode({
            "somewhere": {
              "models": {
                "qwen3:8b": {"tool_call": true},
              },
            },
          }),
        );
        addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
        final client = MockClient(
          (request) async => switch (request.url.path) {
            "/api/tags" => http.Response(
              jsonEncode({
                "models": [
                  {"model": "qwen3:8b"},
                ],
              }),
              200,
            ),
            "/api/show" => http.Response(jsonEncode({"parameters": ""}), 200),
            _ => http.Response("", 404),
          },
        );

        final models = await described(const OllamaProvider(), client);
        expect(models.single.toolCall, isTrue);
      },
    );

    test("what a server does not say of a model is models.dev's", () async {
      knownElsewhere({
        "plain": {
          "name": "Plain 7B",
          "tool_call": true,
          "limit": {"context": 131072, "output": 8192},
        },
      });
      final client = MockClient(
        (request) async => request.url.path == "/api/v1/models"
            ? http.Response(
                jsonEncode({
                  "models": [
                    {
                      "type": "llm",
                      "key": "plain",
                      "capabilities": {"trained_for_tool_use": false},
                    },
                  ],
                }),
                200,
              )
            : http.Response("", 404),
      );

      final plain = (await described(const LmStudioProvider(), client)).single;
      expect(plain.toolCall, isFalse, reason: "the server said");
      expect(plain.name, "Plain 7B");
      expect(plain.context, 131072);
      expect(plain.output, 8192);
    });

    test("LM Studio says what each model it has can do", () async {
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path != "/api/v1/models") {
          return http.Response("", 404);
        }
        return http.Response(
          jsonEncode({
            "models": [
              {
                "type": "llm",
                "key": "google/gemma-4",
                "display_name": "Gemma 4",
                "max_context_length": 262144,
                "loaded_instances": [
                  {
                    "id": "google/gemma-4",
                    "config": {"context_length": 8192},
                  },
                ],
                "capabilities": {"vision": true, "trained_for_tool_use": true},
              },
              {
                "type": "llm",
                "key": "plain",
                "max_context_length": 4096,
                "loaded_instances": <Object>[],
                "capabilities": {
                  "vision": false,
                  "trained_for_tool_use": false,
                },
              },
            ],
          }),
          200,
        );
      });

      final models = await described(const LmStudioProvider(), client);
      expect(models.first.name, "Gemma 4");
      expect(models.first.toolCall, isTrue);
      expect(models.first.readsImages, isTrue);
      // A loaded copy's window, not the most it takes.
      expect(models.first.context, 8192);
      expect(models.last.toolCall, isFalse);
      // Not loaded, so loaded on demand with LM Studio's default.
      expect(models.last.context, isNull);
    });

    test("an endpoint that will not say contributes nothing", () async {
      final provider = OpenAiProvider(
        OpenAiProvider.preset.copyWith(
          modelsEndpoint: "https://example.test/v1/models",
        ),
      );

      expect(
        await provider.describeModels(
          "k",
          httpClient: MockClient((_) async => http.Response("nope", 404)),
        ),
        isEmpty,
      );
    });
  });

  test("a listing that cannot be had keeps what was said before", () async {
    addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
    final server = _Listing();
    final registry = LlmRegistry(
      endpoints: () => [server],
      lookupEnv: (_) => null,
      lookupKey: (_) => null,
    );
    await registry.models();
    expect(server.modelInfo("qwen3")?.toolCall, isTrue);

    server.down = true;
    expect(await registry.models(), isEmpty);
    expect(server.modelInfo("qwen3")?.toolCall, isTrue);
  });
}

class _Listing extends OpenAiProvider {
  _Listing() : super(OpenAiProvider.preset);

  var down = false;

  @override
  Future<List<ServerModel>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async => down
      ? throw http.ClientException("refused")
      : const [ServerModel("qwen3", toolCall: true)];
}
