import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/model_registry.dart";

const _openai = LlmProviderConfig(
  id: "openai",
  catalogId: "openai",
  api: LlmApi.openai,
  baseUrl: "https://api.openai.com/v1",
);

/// A slice of models.dev as it is served: one provider keyed by our preset's
/// models.dev id, one only reachable by its base URL.
final _source = jsonEncode({
  "openai": {
    "models": {
      "gpt-x": {
        "name": "GPT X",
        "tool_call": true,
        "reasoning": true,
        "modalities": {
          "input": ["text", "image"],
          "output": ["text"],
        },
        "limit": {"context": 400000, "output": 128000},
        "cost": {"input": 1.25, "output": 10},
        "release_date": "dropped by the trim",
      },
      "gpt-image-x": {
        "modalities": {
          "input": ["text"],
          "output": ["image"],
        },
        "limit": {"context": 0},
      },
      "whisper-x": {
        "modalities": {
          "input": ["audio"],
          "output": ["text"],
        },
      },
    },
  },
  "somehost": {
    "api": "https://some.host/v1",
    "models": {
      "text-only": {"tool_call": true},
    },
  },
});

void main() {
  tearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);

  group("on-device", () {
    test("the Apple system model answers its constant", () {
      final apple = LlmProviderConfig(
        id: appleProviderId,
        api: LlmApi.openai,
        baseUrl: "",
      );
      expect(modelInfoOf(apple, appleModelId)?.context, 8192);
      expect(modelInfoOf(apple, null)?.context, 8192);
      expect(modelInfoOf(apple, "another-model"), isNull);
    });

    test("nothing is known where there is no provider or no model", () {
      expect(modelInfoOf(null, "gpt-x"), isNull);
      expect(modelInfoOf(_openai, null), isNull);
    });
  });

  group("the catalog", () {
    setUp(() => ModelCatalog.notifier.value = ModelCatalog.parse(_source));

    test("a model is read from the provider of its models.dev id", () {
      final info = modelInfoOf(_openai, "gpt-x")!;
      expect(info.displayName, "GPT X");
      expect(info.readsImages, isTrue);
      expect(info.makesImages, isFalse);
      expect(info.answersTurns, isTrue);
      expect(info.reasoning, isTrue);
      expect((info.context, info.output), (400000, 128000));
      expect((info.inputCost, info.outputCost), (1.25, 10.0));
    });

    test("an image model's zero window is no answer", () {
      final info = modelInfoOf(_openai, "gpt-image-x")!;
      expect(info.makesImages, isTrue);
      expect(info.context, isNull);
    });

    test("a model talks when it takes text and gives text", () {
      expect(modelInfoOf(_openai, "gpt-x")!.talks, isTrue);
      expect(modelInfoOf(_openai, "gpt-image-x")!.talks, isFalse);
      expect(modelInfoOf(_openai, "whisper-x")!.talks, isFalse);
      // Naming no modalities is the ordinary case.
      expect(ModelInfo.fromJson("bare", const {}).talks, isTrue);
    });

    test("a speech model is told from a chat model that also hears", () {
      ModelInfo info(List<String> input, List<String> output) =>
          ModelInfo.fromJson("m", {
            "modalities": {"input": input, "output": output},
          });
      expect(info(["audio"], ["text"]).transcribes, isTrue);
      expect(info(["text"], ["audio"]).speaks, isTrue);
      // Gemini and gpt-audio answer chat completions, not the audio endpoints.
      expect(info(["text", "audio"], ["text"]).transcribes, isFalse);
      expect(info(["text", "audio"], ["text", "audio"]).speaks, isFalse);
    });

    test("a model that hears and answers in speech converses", () {
      ModelInfo info(List<String> input, List<String> output) =>
          ModelInfo.fromJson("m", {
            "modalities": {"input": input, "output": output},
          });
      final realtime = info(["text", "audio"], ["text", "audio"]);
      expect(realtime.converses, isTrue);
      expect(info(["audio"], ["text"]).converses, isFalse);
      expect(info(["text"], ["audio"]).converses, isFalse);
      // And still does after the trimmed cache wrote it down.
      expect(ModelInfo.fromJson("m", realtime.toJson()).converses, isTrue);
      expect(
        ModelInfo.fromJson(
          "m",
          const ModelInfo(id: "m", talks: false, converses: true).toJson(),
        ).converses,
        isTrue,
      );
    });

    test("the speech flags survive the trimmed cache", () {
      final cached = ModelCatalog.parse(
        ModelCatalog.parse(
          jsonEncode({
            "openai": {
              "models": {
                "stt": {
                  "modalities": {
                    "input": ["audio"],
                    "output": ["text"],
                  },
                },
                "tts": {
                  "modalities": {
                    "input": ["text"],
                    "output": ["audio"],
                  },
                },
              },
            },
          }),
        ).toJsonText(),
      );
      expect(cached.lookup(_openai, "stt")!.transcribes, isTrue);
      expect(cached.lookup(_openai, "tts")!.speaks, isTrue);
      expect(cached.lookup(_openai, "tts")!.talks, isFalse);
    });

    test("a turn wants tools and talk, nothing else", () {
      expect(const ModelInfo(id: "a", toolCall: true).answersTurns, isTrue);
      expect(const ModelInfo(id: "b").answersTurns, isFalse);
      expect(
        const ModelInfo(id: "c", toolCall: true, talks: false).answersTurns,
        isFalse,
      );
    });

    test("a provider of our own naming is found by its base URL", () {
      const mine = LlmProviderConfig(
        id: "my-host",
        api: LlmApi.openai,
        baseUrl: "https://some.host/v1/",
      );
      expect(modelInfoOf(mine, "text-only")?.readsImages, isFalse);
      expect(modelInfoOf(mine, "gpt-x"), isNull);
    });

    test("a provider is not matched by its name", () {
      const named = LlmProviderConfig(
        id: "openai",
        name: "openai",
        api: LlmApi.openai,
        baseUrl: "https://gateway.test/v1",
      );
      expect(modelInfoOf(named, "gpt-x"), isNull);
    });

    test("a model added by hand comes before the catalog's", () {
      final custom = _openai.copyWith(
        customModels: [
          const ModelInfo(id: "gpt-x", name: "Mine"),
          const ModelInfo(id: "ft:gpt-x:acme", toolCall: true),
        ],
      );
      expect(modelInfoOf(custom, "gpt-x")?.name, "Mine");
      expect(providerOf(custom).models(ModelCatalog.current).map((m) => m.id), [
        "gpt-x",
        "ft:gpt-x:acme",
        "gpt-image-x",
        "whisper-x",
      ]);
    });

    test("a model Google has retired is not offered", () {
      ModelCatalog.notifier.value = ModelCatalog.parse(
        jsonEncode({
          "google": {
            "models": {"gemini-2.5-flash": {}, "gemini-3.8-flash": {}},
          },
        }),
      );
      const google = LlmProviderConfig(
        id: "google",
        catalogId: "google",
        api: LlmApi.openai,
        baseUrl: "https://generativelanguage.googleapis.com/v1beta/openai",
      );
      expect(providerOf(google).models(ModelCatalog.current).map((m) => m.id), [
        "gemini-3.8-flash",
      ]);
    });

    test(
      "the trimmed copy reads back the same and carries when it was fetched",
      () {
        final at = DateTime.utc(2026, 10, 19);
        final text = ModelCatalog.current.fetchedAt(at).toJsonText();
        expect(text, isNot(contains("release_date")));
        ModelCatalog.notifier.value = ModelCatalog.parse(text);
        expect(ModelCatalog.current.fetched, at);
        expect(
          modelInfoOf(_openai, "gpt-x")?.toJson(),
          ModelCatalog.parse(_source).lookup(_openai, "gpt-x")?.toJson(),
        );
        expect(
          modelInfoOf(
            const LlmProviderConfig(
              id: "x",
              api: LlmApi.openai,
              baseUrl: "https://some.host/v1",
            ),
            "text-only",
          ),
          isNotNull,
        );
      },
    );
  });

  group("what an endpoint said", () {
    tearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);

    test("stands over models.dev, which says the rest", () {
      ModelCatalog.publish(ModelCatalog.parse(_source));
      ModelCatalog.recordServed({
        "openai": const [ServerModel("gpt-x", toolCall: false)],
      });

      final gpt = ModelCatalog.current.lookup(_openai, "gpt-x")!;
      expect(gpt.toolCall, isFalse);
      expect(gpt.context, 400000);
    });

    test("is kept over a newer models.dev, which it reads", () {
      ModelCatalog.recordServed({
        "openai": const [ServerModel("gpt-x", toolCall: false)],
      });
      ModelCatalog.publish(ModelCatalog.parse(_source));

      final gpt = ModelCatalog.current.lookup(_openai, "gpt-x")!;
      expect(gpt.toolCall, isFalse);
      expect(gpt.context, 400000);
    });

    test("changes nothing where it is what was said before", () {
      var published = 0;
      void count() => published++;
      ModelCatalog.notifier.addListener(count);
      addTearDown(() => ModelCatalog.notifier.removeListener(count));
      const said = {
        "openai": [ServerModel("gpt-x", context: 8192)],
      };

      ModelCatalog.recordServed(said);
      ModelCatalog.recordServed(said);
      expect(published, 1);
    });

    test(
      "is kept where the endpoint could not be asked, and dropped with it",
      () {
        ModelCatalog.recordServed({
          "openai": const [ServerModel("gpt-x", context: 8192)],
        });

        ModelCatalog.recordServed({"openai": null});
        expect(ModelCatalog.current.lookup(_openai, "gpt-x")?.context, 8192);

        ModelCatalog.recordServed({});
        expect(ModelCatalog.current.lookup(_openai, "gpt-x"), isNull);
      },
    );
  });
}
