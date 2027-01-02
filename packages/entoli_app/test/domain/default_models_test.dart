import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/model/default_models.dart";
import "package:entoli_core/model/llm_provider.dart";

import "../data/builtin/builtin_fakes.dart";

/// A provider whose account answers [answer] when asked for its defaults.
class _AccountedProvider extends FakeProvider {
  _AccountedProvider(LlmProviderConfig config, this.answer)
    : super(config, (config, key) => FakeLlmClient(const []));

  Future<ModelDefaults?> Function()? answer;
  String? askedWith;

  @override
  Future<ModelDefaults?> askDefaultModels(
    String? apiKey, {
    http.Client? httpClient,
  }) {
    askedWith = apiKey;
    return answer!();
  }
}

LlmProviderConfig _config({String id = "p"}) => LlmProviderConfig(
  id: id,
  api: LlmApi.openai,
  baseUrl: "https://p.test/v1",
  defaultModelId: "preset-chat",
  defaultLightModelId: "preset-light",
);

LlmRegistry _registryOver(List<LlmProvider> providers, {String? storedKey}) =>
    LlmRegistry(
      endpoints: () => providers,
      lookupEnv: (_) => null,
      lookupKey: (_) => storedKey,
    );

void main() {
  setUp(DefaultModelsStore.clear);
  tearDown(DefaultModelsStore.clear);

  group("ModelDefaults", () {
    test("two of the same chat model are one", () {
      expect(
        const ModelDefaults(chat: "chat"),
        const ModelDefaults(chat: "chat"),
      );
      expect(
        const ModelDefaults(chat: "chat").hashCode,
        const ModelDefaults(chat: "chat").hashCode,
      );
      expect(const ModelDefaults(chat: "chat"), isNot(const ModelDefaults()));
      expect(
        const ModelDefaults(chat: "chat", light: "light"),
        isNot(const ModelDefaults(chat: "chat")),
      );
    });

    test("an update naming only its chat model keeps the light one", () {
      const preset = ModelDefaults(chat: "preset-chat", light: "preset-light");

      expect(
        preset.over(const ModelDefaults(chat: "plan-chat")),
        const ModelDefaults(chat: "plan-chat", light: "preset-light"),
      );
      expect(preset.over(const ModelDefaults()), preset);
    });
  });

  group("DefaultModelsStore", () {
    test("records what a provider answered, by id", () {
      DefaultModelsStore.record({"p": const ModelDefaults(chat: "plan-chat")});

      expect(
        DefaultModelsStore.of("p"),
        const ModelDefaults(chat: "plan-chat"),
      );
      expect(DefaultModelsStore.of("other"), isNull);
    });

    test("an unanswered ask keeps what the provider said last time", () {
      DefaultModelsStore.record({"p": const ModelDefaults(chat: "first")});
      DefaultModelsStore.record({"p": null});

      expect(DefaultModelsStore.of("p")?.chat, "first");
    });

    test("a provider no longer configured loses its answer", () {
      DefaultModelsStore.record({"p": const ModelDefaults(chat: "first")});
      DefaultModelsStore.record({"q": const ModelDefaults(chat: "second")});

      expect(DefaultModelsStore.of("p"), isNull);
      expect(DefaultModelsStore.of("q")?.chat, "second");
    });

    test("publishes nothing when nothing changed", () {
      var published = 0;
      void count() => published++;
      DefaultModelsStore.notifier.addListener(count);
      addTearDown(() => DefaultModelsStore.notifier.removeListener(count));

      DefaultModelsStore.record({"p": const ModelDefaults(chat: "first")});
      DefaultModelsStore.record({"p": const ModelDefaults(chat: "first")});

      expect(published, 1);
    });
  });

  group("a provider's default models", () {
    test("are its preset's until an account answers", () {
      final provider = _AccountedProvider(_config(), () async => null);

      expect(provider.chatModel, "preset-chat");
      expect(provider.lightModel, "preset-light");
    });

    test(
      "follow the account's chat model, keeping the preset's light one",
      () async {
        final provider = _AccountedProvider(
          _config(),
          () async => const ModelDefaults(chat: "plan-chat"),
        );

        await _registryOver([provider]).models();

        expect(provider.chatModel, "plan-chat");
        expect(provider.lightModel, "preset-light");
      },
    );

    test("follow the account's light model where it names one", () async {
      final provider = _AccountedProvider(
        _config(),
        () async => const ModelDefaults(chat: "plan-chat", light: "plan-chat"),
      );

      await _registryOver([provider]).models();

      expect(provider.lightModel, "plan-chat");
    });

    test("are asked with the key the turns would use", () async {
      final provider = _AccountedProvider(_config(), () async => null);

      await _registryOver([provider], storedKey: "sk-stored").models();

      expect(provider.askedWith, "sk-stored");
    });

    test("a second ask that answers nothing keeps the first", () async {
      final provider = _AccountedProvider(
        _config(),
        () async => const ModelDefaults(chat: "first"),
      );
      final registry = _registryOver([provider]);
      await registry.models();

      provider.answer = () async => null;
      await registry.models();

      expect(provider.chatModel, "first");
    });

    test(
      "a provider whose ask fails keeps its preset and the listing still answers",
      () async {
        final failing = _AccountedProvider(
          _config(id: "failing"),
          () async => throw Exception("no answer"),
        );
        final listed = FakeProvider(
          _config(id: "listed"),
          (config, key) => FakeLlmClient(const []),
        );

        final models = await _registryOver([failing, listed]).models();

        expect(failing.chatModel, "preset-chat");
        expect(models.map((m) => m.modelId), contains("fake-model"));
      },
    );

    test(
      "an account with no default of its own falls back to the preset",
      () async {
        final provider = _AccountedProvider(
          _config(),
          () async => const ModelDefaults(chat: "first"),
        );
        final registry = _registryOver([provider]);
        await registry.models();

        provider.answer = () async => const ModelDefaults();
        await registry.models();

        expect(provider.chatModel, "preset-chat");
        expect(provider.lightModel, "preset-light");
      },
    );
  });
}
