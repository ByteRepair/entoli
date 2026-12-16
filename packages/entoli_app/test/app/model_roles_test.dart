import "package:entoli_app/app/settings/model_roles.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show GoogleProvider, OpenAiProvider;
import "package:entoli_app/data/local/apple_fm.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart" show localProviderId;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  const other = LlmProviderConfig(
    id: "other",
    name: "Other",
    api: LlmApi.openai,
    baseUrl: "https://o.example/v1",
    defaultModelId: "big",
    defaultLightModelId: "small",
  );

  test(
    "on an Apple device, titles and verdicts stay on its own model",
    () async {
      final app = TestApp.create(appleFm: const AppleFm(AppleFmProbe("ok")));
      addTearDown(app.dispose);
      final notifier = app.container.read(appSettingsProvider.notifier);
      AppSettings settings() => app.container.read(appSettingsProvider);

      expect(settings().titleProviderId, appleProviderId);
      expect(settings().classifierProviderId, appleProviderId);

      await notifier.upsertProvider(testProvider, adopt: true);
      expect(settings().defaultProviderId, testProviderId);
      expect(settings().titleProviderId, appleProviderId);
      expect(settings().classifierProviderId, appleProviderId);
    },
  );

  test("a new provider fills only the roles it suggests a model for", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);
    const chatOnly = LlmProviderConfig(
      id: "chat-only",
      name: "Chat only",
      api: LlmApi.openai,
      baseUrl: "https://c.example/v1",
      defaultModelId: "big",
    );

    await notifier.upsertProvider(chatOnly);
    expect(settings().defaultProviderId, chatOnly.id);
    expect(settings().titleProviderId, isNull);
    expect(settings().classifierProviderId, isNull);
    expect(settings().imageProviderId, isNull);

    const openAi = OpenAiProvider.preset;
    await notifier.upsertProvider(openAi.copyWith(id: "openai"));
    expect(settings().defaultProviderId, chatOnly.id);
    expect(settings().classifierProviderId, "openai");
    expect(settings().titleProviderId, "openai");
    expect(settings().imageProviderId, "openai");
    expect(settings().imageModelId, isNull);
  });

  test("a new provider's voice models are picked where none were", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);

    await notifier.upsertProvider(GoogleProvider.preset.copyWith(id: "google"));
    expect(voiceRecognitionSlot.pick(settings()), (
      providerId: "google",
      modelId: "gemini-flash-lite-latest",
    ));
    expect(voiceSpeechSlot.pick(settings())?.providerId, "google");
    expect(voiceLiveSlot.pick(settings()), (
      providerId: "google",
      modelId: "gemini-4-live",
    ));

    // What was picked stays where it was.
    await notifier.upsertProvider(OpenAiProvider.preset.copyWith(id: "openai"));
    expect(voiceLiveSlot.pick(settings())?.providerId, "google");
    expect(voiceRecognitionSlot.pick(settings())?.providerId, "google");
  });

  test("a new provider leaves an on-device voice pick alone", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    await notifier.setVoiceModel(
      voiceRecognitionSlot,
      onDevice("whisper-tiny"),
    );

    await notifier.upsertProvider(GoogleProvider.preset.copyWith(id: "google"));
    expect(voiceRecognitionSlot.pick(app.container.read(appSettingsProvider)), (
      providerId: localProviderId,
      modelId: "whisper-tiny",
    ));
  });

  test("a role turned off stays off when another provider is added", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    await notifier.upsertProvider(OpenAiProvider.preset.copyWith(id: "openai"));
    await notifier.putAll({
      SettingKeys.imageProviderId: null,
      SettingKeys.imageModelId: null,
    });

    await notifier.upsertProvider(
      OpenAiProvider.preset.copyWith(id: "openai-2"),
    );
    expect(app.container.read(appSettingsProvider).imageProviderId, isNull);
  });

  test(
    "a short ask no provider suggests for follows the adopted model",
    () async {
      final app = TestApp.create(config: memoryConfig());
      addTearDown(app.dispose);
      final notifier = app.container.read(appSettingsProvider.notifier);
      await notifier.putAll({
        SettingKeys.defaultProviderId: "local",
        SettingKeys.defaultModelId: "tiny",
      });
      expect(notifier.roleDefault(titleRole), (
        providerId: "local",
        modelId: "tiny",
      ));
    },
  );

  test("a role's default is the first suggesting provider's pick", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    const classifier = classifierRole;
    expect(notifier.roleDefault(classifier), (providerId: null, modelId: null));

    await notifier.upsertProvider(testProvider);
    await notifier.upsertProvider(other);
    await notifier.putAll({
      SettingKeys.classifierProviderId: other.id,
      SettingKeys.classifierModelId: "small",
    });
    expect(notifier.roleDefault(classifier), (
      providerId: testProviderId,
      modelId: null,
    ));
  });

  test("a removed provider's roles are filled by the next one added", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);

    await notifier.upsertProvider(testProvider);
    expect(settings().classifierProviderId, testProviderId);

    await notifier.setProviders(const []);
    expect(settings().classifierProviderId, isNull);
    expect(settings().titleProviderId, isNull);

    await notifier.upsertProvider(other);
    expect(settings().defaultProviderId, other.id);
    expect(settings().titleProviderId, other.id);
    expect(settings().memoryProviderId, other.id);
    expect(settings().classifierProviderId, other.id);
  });

  test("a provider a sync replaced hands its roles and chats over", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);

    await notifier.upsertProvider(testProvider);
    expect(settings().defaultProviderId, testProviderId);
    final model = settings().defaultModelId;

    await notifier.setProviders([other], replacedBy: {testProviderId: "other"});
    expect(settings().defaultProviderId, "other");
    expect(settings().defaultModelId, model);
    expect(settings().providerNow(testProviderId), "other");
    expect(settings().providerNow("other"), "other");
  });

  test(
    "a removed provider's roles move to the one left's suggestions",
    () async {
      final app = TestApp.create(config: memoryConfig());
      addTearDown(app.dispose);
      final notifier = app.container.read(appSettingsProvider.notifier);
      AppSettings settings() => app.container.read(appSettingsProvider);
      await notifier.upsertProvider(testProvider);
      await notifier.upsertProvider(other);
      await notifier.put(SettingKeys.defaultModelId, "claude-sonnet-4");
      await notifier.put(SettingKeys.imageProviderId, testProviderId);
      expect(settings().defaultProviderId, testProviderId);

      await notifier.setProviders([other]);

      for (final role in [
        settings().defaultProviderId,
        settings().titleProviderId,
        settings().classifierProviderId,
        settings().memoryProviderId,
      ]) {
        expect(role, other.id);
      }
      expect(settings().defaultModelId, isNull);
      // Nothing left suggests an image model, so that role alone is Off.
      expect(settings().imageProviderId, isNull);
    },
  );

  test("a model its provider stops listing moves to its suggestion", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);
    await notifier.upsertProvider(testProvider);
    await notifier.put(SettingKeys.defaultModelId, "llama-3");

    // models.dev drops llama-3.
    seedCatalog([
      for (final m in testProviderModels)
        if (m.modelId != "llama-3") m,
    ]);
    await pumpEventQueue();

    expect(settings().defaultProviderId, testProviderId);
    expect(settings().defaultModelId, isNull);
  });

  test("a model only an endpoint's own list could name is left", () async {
    final app = TestApp.create(config: memoryConfig());
    addTearDown(app.dispose);
    final notifier = app.container.read(appSettingsProvider.notifier);
    AppSettings settings() => app.container.read(appSettingsProvider);
    await notifier.upsertProvider(
      testProvider.copyWith(modelsEndpoint: "https://test.example/v1/models"),
    );
    await notifier.put(SettingKeys.defaultModelId, "loaded-elsewhere");

    seedCatalog(testProviderModels);
    await pumpEventQueue();

    expect(settings().defaultModelId, "loaded-elsewhere");
  });

  group("ModelRoleKeeper", () {
    const chat = ModelSlot((
      provider: SettingKeys.defaultProviderId,
      model: SettingKeys.defaultModelId,
    ), suggested: LlmProviderConfig.chatDefaultOf);
    const keeper = ModelRoleKeeper([chat]);

    AppSettings named(ModelChoice choice) {
      final s = AppSettings(llmProviders: const [testProvider, other]);
      chat.assign(s, choice);
      return s;
    }

    test("a provider with no list in hand drops nothing", () {
      final s = named((providerId: testProviderId, modelId: "anything"));
      expect(keeper.keep(s), isFalse);
      expect(chat.of(s).modelId, "anything");
    });

    test("an Off the user chose stays Off", () {
      final s = named((providerId: null, modelId: null));
      expect(keeper.keep(s, gone: {testProviderId}), isFalse);
    });

    test("a listed model stays; a dropped one goes to its provider's", () {
      final s = named((providerId: other.id, modelId: "kept"));
      expect(
        keeper.keep(
          s,
          listed: {
            other.id: {"kept"},
          },
        ),
        isFalse,
      );
      keeper.keep(
        s,
        listed: {
          other.id: {"something-else"},
        },
      );
      expect(chat.of(s), (providerId: other.id, modelId: null));
    });

    test("a short ask goes to the device's own model first", () {
      const title = ModelSlot(
        (
          provider: SettingKeys.titleProviderId,
          model: SettingKeys.titleModelId,
        ),
        suggested: LlmProviderConfig.lightDefaultOf,
        shortAsk: true,
      );
      final s = AppSettings(llmProviders: const [testProvider, other]);
      title.assign(s, (providerId: testProviderId, modelId: null));
      const device = (providerId: "device", modelId: "small");

      const ModelRoleKeeper([
        title,
      ]).keep(s, gone: {testProviderId}, device: {title.keys: device});

      expect(title.of(s), device);
    });

    test("a voice goes to the system's engine only with no provider", () {
      const voice = ModelSlot((
        provider: SettingKeys.voiceSpeechProviderId,
        model: SettingKeys.voiceSpeechModelId,
      ), suggested: LlmProviderConfig.lightDefaultOf);
      const keeper = ModelRoleKeeper([voice]);
      const system = (providerId: "device", modelId: "system-speech");
      final device = {voice.keys: system};
      final s = AppSettings(llmProviders: const [testProvider, other]);
      voice.assign(s, (providerId: testProviderId, modelId: null));

      expect(keeper.defaultOf(s, voice, device: device), (
        providerId: testProviderId,
        modelId: null,
      ));
      keeper.keep(s, gone: {testProviderId}, device: device);
      expect(voice.of(s), (providerId: other.id, modelId: null));
      keeper.keep(s, gone: {testProviderId, other.id}, device: device);
      expect(voice.of(s), system);

      s.llmProviders = const [];
      expect(keeper.defaultOf(s, voice, device: device), system);
    });

    test("with no provider suggesting one, it is Off", () {
      final s = named((providerId: testProviderId, modelId: null));
      keeper.keep(s, gone: {testProviderId, other.id});
      expect(chat.of(s), (providerId: null, modelId: null));
    });
  });
}
