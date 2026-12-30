import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/origin.dart";

import "../data/builtin/builtin_fakes.dart";
import "../harness.dart";

void main() {
  group("reading one out of settings", () {
    test("keeps everything it was written with", () {
      final provider = LlmProviderConfig.fromJson(const {
        "id": "openrouter",
        "api": "openai",
        "baseUrl": "https://openrouter.ai/api/v1",
        "name": "OpenRouter",
        "catalogId": "openrouter",
        "modelsEndpoint": "https://openrouter.ai/api/v1/models",
      });

      expect(provider!.id, "openrouter");
      expect(provider.api, LlmApi.openai);
      expect(provider.displayName, "OpenRouter");
      expect(provider.catalogId, "openrouter");
      expect(provider.modelsEndpoint, "https://openrouter.ai/api/v1/models");
      // Nothing here carries a key.
      expect(
        provider.resolveKeyWith(
          (name) => name == "ANTHROPIC_API_KEY" ? "x" : null,
        ),
        isNull,
      );
    });

    test("defaults to the OpenAI shape, which most of them speak", () {
      final provider = LlmProviderConfig.fromJson(const {
        "id": "x",
        "baseUrl": "https://x.test/v1",
      });

      expect(provider!.api, LlmApi.openai);
      expect(provider.modelsEndpoint, isNull);
      expect(provider.displayName, "x");
    });

    test("a named entry's models.dev id is its own, and may be none", () {
      final provider = LlmProviderConfig.fromJson(const {
        "id": "4f1c",
        "name": "Work",
        "baseUrl": "https://x.test/v1",
      });

      expect(provider!.displayName, "Work");
      expect(provider.catalogId, isNull);
    });

    test("an entry missing its id or its URL is dropped", () {
      expect(
        LlmProviderConfig.fromJson(const {"baseUrl": "https://x.test"}),
        isNull,
      );
      expect(LlmProviderConfig.fromJson(const {"id": "x"}), isNull);
      expect(LlmProviderConfig.fromJson("not a map"), isNull);
    });
    test("a CLI entry is its program and environment, with no URL", () {
      const written = LlmProviderConfig(
        id: "c",
        name: "Claude",
        api: LlmApi.claudeCli,
        baseUrl: "",
        command: "/opt/claude",
        env: {"CLAUDE_CONFIG_DIR": "/tmp/c"},
      );
      final read = LlmProviderConfig.fromJson(
        jsonDecode(jsonEncode(written.toJson())),
      );

      expect(read!.api, LlmApi.claudeCli);
      expect(read.command, "/opt/claude");
      expect(read.env, {"CLAUDE_CONFIG_DIR": "/tmp/c"});
      // An HTTP entry with no URL is still half-written.
      expect(
        LlmProviderConfig.fromJson(const {"id": "x", "api": "anthropic"}),
        isNull,
      );
    });

    test("an API this build does not know reads as OpenAI's", () {
      final read = LlmProviderConfig.fromJson(const {
        "id": "x",
        "api": "from-the-future",
        "baseUrl": "https://x.test/v1",
      });
      expect(read!.api, LlmApi.openai);
    });

    test("its hand-added models travel in its portable form", () {
      final provider = LlmProviderConfig.fromJson(const {
        "id": "p1",
        "api": "openai",
        "baseUrl": "https://x.test/v1",
        "name": "Example",
        "customModels": {
          "mine": {
            "name": "Mine",
            "tool_call": true,
            "limit": {"context": 8192},
          },
        },
      })!;
      final portable =
          jsonDecode(jsonEncode(provider.toPortableJson()))
              as Map<String, dynamic>;
      expect(portable.containsKey("id"), isFalse);
      final read = LlmProviderConfig.fromPortable("p1", portable)!;
      expect(read.customModels.single.id, "mine");
      expect(read.customModels.single.name, "Mine");
      expect(read.customModels.single.context, 8192);
      expect(read.customModels.single.toolCall, isTrue);
    });

    test("read back here, it keeps this machine's program and environment", () {
      const mine = LlmProviderConfig(
        api: LlmApi.codexCli,
        baseUrl: "",
        id: "p1",
        name: "Work",
        command: "/usr/local/bin/codex",
        env: {"OPENAI_API_KEY": "secret"},
      );
      final portable =
          jsonDecode(jsonEncode(mine.toPortableJson())) as Map<String, dynamic>;
      expect(portable.containsKey("command"), isFalse);
      expect(portable.containsKey("env"), isFalse);
      final read = LlmProviderConfig.fromPortable("p1", portable, here: mine)!;
      expect(read.command, "/usr/local/bin/codex");
      expect(read.env, {"OPENAI_API_KEY": "secret"});
    });
  });

  group("finding the key", () {
    const named = LlmProviderConfig(
      id: "anthropic",
      api: LlmApi.anthropic,
      baseUrl: "https://api.anthropic.com/v1",
      apiKeyEnv: "ANTHROPIC_API_KEY",
    );

    test("the environment answers", () {
      expect(named.resolveKey(const {"ANTHROPIC_API_KEY": "sk-env"}), "sk-env");
    });

    test("an empty variable is no key at all", () {
      expect(named.resolveKey(const {"ANTHROPIC_API_KEY": ""}), isNull);
      expect(named.resolveKey(const {}), isNull);
    });
  });

  group("the presets", () {
    test("cover the endpoints worth naming, each with a versioned root", () {
      expect(
        llmProviderPresets.map((p) => p.config.catalogId),
        containsAll([
          "anthropic",
          "openai",
          "openrouter",
          "ollama-cloud",
          "ollama",
        ]),
      );
      for (final preset in llmProviderPresets.map((p) => p.config)) {
        expect(
          preset.baseUrl,
          contains(RegExp(r"/v\d")),
          reason: preset.catalogId,
        );
        // A preset names a variable, never key material: nothing shipped
        // carries a credential.
        expect(
          preset.toJson().containsKey("apiKey"),
          isFalse,
          reason: preset.catalogId,
        );
        expect(preset.id, isEmpty, reason: preset.catalogId);
      }
    });
  });

  group("through settings.json", () {
    test("settings written before any of this still load", () async {
      final config = tempConfig("agent_chat_providers_old_");
      await config.documents.write(
        config.settingsFile,
        jsonEncode({"defaultModelId": "gpt-x"}),
      );

      final loaded = settingsIn(config).appAt(SettingsOrigin.here);

      expect(loaded.defaultModelId, "gpt-x");
      expect(loaded.llmProviders, isEmpty);
      // The default for a fresh file is auto, which with no classifier
      // configured amounts to ask.
      expect(loaded.approveMode, ApproveMode.auto);
    });

    test(
      "a provider entry that is broken does not take the rest with it",
      () async {
        final config = tempConfig("agent_chat_providers_bad_");
        await config.documents.write(
          config.settingsFile,
          jsonEncode({
            "llmProviders": [
              {"id": "good", "baseUrl": "https://good.test/v1"},
              {"baseUrl": "https://nameless.test/v1"},
            ],
          }),
        );

        expect(
          settingsIn(
            config,
          ).appAt(SettingsOrigin.here).llmProviders.map((p) => p.id),
          ["good"],
        );
      },
    );
  });

  group("the registry", () {
    late List<LlmProviderConfig> providers;
    late Map<String, String> environment;
    late List<String> built;

    LlmRegistry registryOver() {
      built = [];
      return LlmRegistry(
        endpoints: () => [
          for (final provider in providers)
            FakeProvider(provider, (config, key) {
              built.add("${config.id}:$key");
              return FakeLlmClient(const []);
            }),
        ],
        lookupEnv: (name) => environment[name],
        lookupKey: (_) => null,
      );
    }

    setUp(() {
      environment = {};
      providers = const [
        LlmProviderConfig(
          id: "fake",
          api: LlmApi.openai,
          baseUrl: "https://fake.test/v1",
        ),
      ];
    });

    test("the same provider is built once and reused", () {
      final registry = registryOver();

      expect(registry.clientFor("fake"), same(registry.clientFor("fake")));
      expect(built, hasLength(1));
    });

    test("a URL edited in settings reaches the next turn", () {
      final registry = registryOver();
      registry.clientFor("fake");

      providers = [providers.single.copyWith(baseUrl: "https://moved.test/v1")];
      registry.clientFor("fake");

      expect(built, hasLength(2));
    });

    test(
      "the model list is what each provider lists, with no client built",
      () async {
        expect((await registryOver().models()).single.modelId, "fake-model");
        expect(built, isEmpty);
      },
    );

    test("closing it closes what it opened", () {
      final registry = registryOver();
      final client = registry.clientFor("fake")! as FakeLlmClient;

      registry.close();

      expect(client.closed, isTrue);
    });
  });

  group("the registry over stored keys", () {
    LlmRegistry registryOver(Map<String, String> stored) => LlmRegistry(
      endpoints: () => [
        for (final provider in [
          const LlmProviderConfig(
            id: "fake",
            api: LlmApi.openai,
            baseUrl: "https://fake.test/v1",
            apiKeyEnv: "FAKE_API_KEY",
          ),
        ])
          FakeProvider(provider, (config, key) => FakeLlmClient(const [])),
      ],
      lookupEnv: (name) => name == "FAKE_API_KEY" ? "sk-env" : null,
      lookupKey: (id) => stored[id],
    );

    test("a stored key wins over the named environment variable", () {
      expect(
        registryOver({"fake": "sk-stored"}).resolveKeyFor(
          const LlmProviderConfig(
            id: "fake",
            api: LlmApi.openai,
            baseUrl: "https://fake.test/v1",
          ),
        ),
        "sk-stored",
      );
    });

    test(
      "with nothing stored the named environment variable is still asked",
      () {
        expect(
          registryOver(const {}).resolveKeyFor(
            const LlmProviderConfig(
              id: "fake",
              api: LlmApi.openai,
              baseUrl: "https://fake.test/v1",
              apiKeyEnv: "FAKE_API_KEY",
            ),
          ),
          "sk-env",
        );
      },
    );

    test("an edited stored key rebuilds the client", () {
      final stored = <String, String>{"fake": "sk-1"};
      final registry = LlmRegistry(
        endpoints: () => [
          providerOf(
            const LlmProviderConfig(
              id: "fake",
              api: LlmApi.openai,
              baseUrl: "https://fake.test/v1",
            ),
          ),
        ],
        lookupEnv: (_) => null,
        lookupKey: (id) => stored[id],
      );
      final first = registry.clientFor("fake");

      stored["fake"] = "sk-2";
      final second = registry.clientFor("fake");

      expect(second, isNot(same(first)));
    });
  });
}
