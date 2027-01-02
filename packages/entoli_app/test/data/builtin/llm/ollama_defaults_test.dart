import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:entoli_core/agent/llm/providers/hosted.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/default_models.dart";

void main() {
  group("Ollama Cloud's default models", () {
    setUp(DefaultModelsStore.clear);
    tearDown(DefaultModelsStore.clear);

    test("are the preset's until the plan answers", () {
      const provider = OllamaCloudProvider();

      expect(provider.chatModel, "deepseek-v4.1-flash:1214");
      expect(provider.lightModel, "gemma4:31b");
    });

    Future<ModelDefaults?> asked(Map<String, dynamic> balance) =>
        const OllamaCloudProvider().askDefaultModels(
          "key",
          httpClient: MockClient(
            (_) async => http.Response(jsonEncode(balance), 200),
          ),
        );

    test("a paid plan's allowance buys the flagship", () async {
      expect(
        await asked({
          "included": {
            "balance_usd": 300,
            "allowance_usd": 300,
            "period": {"from": "2026-12-22T15:24:58Z"},
          },
          "purchased": {"balance_usd": 0},
        }),
        const ModelDefaults(chat: "glm-5.4"),
      );
    });

    test("the smallest paid allowance is enough", () async {
      expect(
        await asked({
          "included": {"balance_usd": 60, "allowance_usd": 60},
          "purchased": {"balance_usd": 0},
        }),
        const ModelDefaults(chat: "glm-5.4"),
      );
    });

    test("a free allowance has no default of its own", () async {
      expect(
        await asked({
          "included": {"balance_usd": 5, "allowance_usd": 5},
          "purchased": {"balance_usd": 0},
        }),
        const ModelDefaults(),
      );
    });

    test("a plan from before credits has no default of its own", () async {
      expect(
        await asked({
          "included": {
            "session": {"remaining_percent": 75},
            "weekly": {"remaining_percent": 40},
          },
          "purchased": {"balance_usd": 0},
        }),
        const ModelDefaults(),
      );
    });

    test("an answer with nothing in it has no default of its own", () async {
      expect(await asked({}), const ModelDefaults());
    });

    test("a paid plan that became free loses the flagship", () async {
      DefaultModelsStore.record({"p": const ModelDefaults(chat: "glm-5.4")});

      DefaultModelsStore.record({
        "p": await asked({
          "included": {"balance_usd": 5, "allowance_usd": 5},
          "purchased": {"balance_usd": 0},
        }),
      });

      expect(DefaultModelsStore.of("p"), const ModelDefaults());
    });

    test("asks ollama.com's /api/balance, with the key", () async {
      Uri? url;
      String? auth;
      await const OllamaCloudProvider().askDefaultModels(
        "sk-key",
        httpClient: MockClient((request) async {
          url = request.url;
          auth = request.headers["authorization"];
          return http.Response("{}", 200);
        }),
      );

      expect(url.toString(), "https://ollama.com/api/balance");
      expect(auth, "Bearer sk-key");
    });

    test("an endpoint that answers otherwise is a failure, not nothing", () {
      expect(
        const OllamaCloudProvider().askDefaultModels(
          "key",
          httpClient: MockClient((_) async => http.Response("nope", 500)),
        ),
        throwsA(isA<LlmException>()),
      );
    });
  });
}
