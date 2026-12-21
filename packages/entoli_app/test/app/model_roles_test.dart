import "package:entoli_app/app/settings/model_roles.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show
        AnthropicProvider,
        GoogleProvider,
        OllamaProvider,
        OpenAiProvider,
        providerOf;
import "package:entoli_app/data/local/apple_fm.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/local_model.dart"
    show appleProviderId, localProviderId;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

/// Which model answers each setting, and what is stored of it.
void main() {
  const none = (providerId: null, modelId: null);
  const other = LlmProviderConfig(
    id: "other",
    name: "Other",
    api: LlmApi.openai,
    baseUrl: "https://o.example/v1",
    defaultModelId: "big",
    defaultLightModelId: "small",
    customModels: [
      ModelInfo(id: "big", toolCall: true),
      ModelInfo(id: "small", toolCall: true),
    ],
  );
  final anthropic = AnthropicProvider.preset.copyWith(id: "anthropic");
  final amy = speechModels.first.id;
  final google = GoogleProvider.preset.copyWith(id: "google");
  final openAi = OpenAiProvider.preset.copyWith(
    id: "openai",
    customModels: [const ModelInfo(id: "gpt-x", toolCall: true)],
  );

  group("what Automatic comes to", () {
    AppSettings settings(
      List<LlmProviderConfig> providers, [
      ModelChoice chat = none,
    ]) {
      final s = AppSettings(llmProviders: providers);
      assignRole(s, defaultRole, chat);
      return s;
    }

    /// A device running the providers [s] sets up, and its own with [voices]
    /// downloaded.
    DeviceModels deviceOf(
      AppSettings s, {
      Set<String> voices = const {},
      bool cutsUtterances = true,
    }) {
      final app = TestApp.create(config: memoryConfig(), voiceModels: voices);
      addTearDown(app.dispose);
      return DeviceModels(
        serving: [
          for (final config in s.llmProviders) providerOf(config),
          ...app.container.read(deviceModelsProvider).serving,
        ],
        cutsUtterances: cutsUtterances,
      );
    }

    ModelChoice automatic(
      AppSettings s,
      ModelRoleKeys keys, {
      Set<String> voices = const {},
    }) => modelRoles.automatic(
      s,
      modelRoles.slotOf(keys),
      deviceOf(s, voices: voices),
    );

    final speaker = (providerId: localProviderId, modelId: amy);

    test("the chat model's provider comes before those listed ahead", () {
      final s = settings(
        [google, openAi],
        (providerId: openAi.id, modelId: "gpt-x"),
      );
      for (final keys in [titleRole, memoryRole, imageRole]) {
        expect(automatic(s, keys).providerId, openAi.id);
      }
    });

    test("then the others, as they are listed", () {
      final s = settings(
        [anthropic, google, openAi],
        (providerId: anthropic.id, modelId: null),
      );
      expect(automatic(s, titleRole).providerId, anthropic.id);
      expect(automatic(s, imageRole).providerId, google.id);
      expect(automatic(s, voiceLiveSlot.keys).providerId, google.id);
    });

    test("this device comes after every provider", () {
      expect(
        automatic(
          settings([google]),
          voiceSpeechSlot.keys,
          voices: {amy},
        ).providerId,
        google.id,
      );
      expect(
        automatic(settings([anthropic]), voiceSpeechSlot.keys, voices: {amy}),
        speaker,
      );
    });

    test("a local server's model runs what its listing says it can", () {
      addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
      final ollama = providerOf(OllamaProvider.preset);
      final device = DeviceModels(serving: [ollama]);
      bool runsChats(String id) => device.serves(
        modelRoles.slotOf(defaultRole),
        (providerId: ollama.id, modelId: id),
      );
      ModelCatalog.recordServed({
        ollama.id: const [
          ServerModel("qwen3", toolCall: true, context: 32768),
          ServerModel("plain", toolCall: false, context: 32768),
        ],
      });
      expect(runsChats("qwen3"), isTrue);
      expect(runsChats("plain"), isFalse);
      expect(ollama.modelInfo("qwen3")?.context, 32768);
    });

    test("a chat on this device keeps what it can here", () {
      final app = TestApp.create(
        config: memoryConfig(),
        localModels: {"tiny"},
        voiceModels: {amy},
        localRuntime: FakeLocalRuntime(),
      );
      addTearDown(app.dispose);
      const local = (providerId: localProviderId, modelId: "tiny");
      final s = settings([google], local);
      final device = DeviceModels(
        serving: [
          providerOf(google),
          ...app.container.read(deviceModelsProvider).serving,
        ],
      );
      ModelChoice of(ModelRoleKeys keys) =>
          modelRoles.automatic(s, modelRoles.slotOf(keys), device);
      expect(of(titleRole), local);
      expect(of(voiceSpeechSlot.keys), speaker);
      // Nothing here makes images.
      expect(of(imageRole).providerId, google.id);
    });

    test(
      "a download this device runs with too small a window runs no chat",
      () {
        final app = TestApp.create(
          config: memoryConfig(),
          localModels: {"tiny"},
          localRuntime: FakeLocalRuntime(context: 8192),
        );
        addTearDown(app.dispose);
        const local = (providerId: localProviderId, modelId: "tiny");
        final device = app.container.read(deviceModelsProvider);
        expect(device.serves(modelRoles.slotOf(defaultRole), local), isFalse);
        expect(device.serves(modelRoles.slotOf(titleRole), local), isTrue);
      },
    );

    test("the chat's own model answers where its provider suggests none", () {
      const bare = LlmProviderConfig(
        id: "bare",
        api: LlmApi.openai,
        baseUrl: "https://b.example/v1",
        customModels: [ModelInfo(id: "mine", toolCall: true)],
      );
      const chat = (providerId: "bare", modelId: "mine");
      final s = settings([google, bare], chat);
      expect(automatic(s, titleRole), chat);
      expect(automatic(s, voiceSpeechSlot.keys).providerId, google.id);
    });

    test("a role no provider can answer here passes them by", () {
      final s = settings([google]);
      final listener = recognitionModels.first.id;
      final system = (providerId: localProviderId, modelId: listener);
      final device = deviceOf(s, voices: {listener}, cutsUtterances: false);
      expect(
        modelRoles.automatic(
          s,
          modelRoles.slotOf(voiceRecognitionSlot.keys),
          device,
        ),
        system,
      );
      // Nor is a pick carried from another device followed.
      voiceRecognitionSlot.assign(s, (providerId: google.id, modelId: null));
      expect(voiceRecognitionSlot.of(modelRoles.resolve(s, device)), system);
      // Off is Off here as anywhere.
      voiceRecognitionSlot.assign(s, modelOff);
      expect(voiceRecognitionSlot.of(modelRoles.resolve(s, device)), none);
    });

    test("a pick that cannot do the job is passed by for the next", () {
      final s = settings([anthropic, google]);
      final device = deviceOf(s);
      ModelChoice answers(ModelRoleKeys keys) =>
          modelRoles.slotOf(keys).of(modelRoles.resolve(s, device));
      // Anthropic suggests no image model, and its chat model does not speak.
      assignRole(s, imageRole, (providerId: anthropic.id, modelId: null));
      voiceSpeechSlot.assign(s, (
        providerId: anthropic.id,
        modelId: "claude-sonnet-4",
      ));
      expect(answers(imageRole).providerId, google.id);
      expect(answers(voiceSpeechSlot.keys).providerId, google.id);
    });

    test("nothing to answer is nothing", () {
      expect(automatic(settings([anthropic]), imageRole), none);
      expect(automatic(settings(const []), defaultRole), none);
    });
  });

  group("settings", () {
    late TestApp app;
    late AppSettingsNotifier notifier;
    ModelChoice held(ModelRoleKeys keys) =>
        modelRoles.slotOf(keys).of(app.container.read(appSettingsProvider));
    ModelChoice shown(ModelRoleKeys keys) =>
        app.container.read(pickedModelProvider(keys));
    ModelChoice answers(ModelRoleKeys keys) => modelRoles
        .slotOf(keys)
        .of(app.container.read(resolvedSettingsProvider));

    void start({AppleFm? appleFm, Set<String> voiceModels = const {}}) {
      app = TestApp.create(
        config: memoryConfig(),
        appleFm: appleFm,
        voiceModels: voiceModels,
      );
      addTearDown(app.dispose);
      notifier = app.container.read(appSettingsProvider.notifier);
    }

    test("a provider is used at once, and none of it is written", () async {
      start();
      await notifier.upsertProvider(google);
      for (final slot in modelRoles.slots) {
        expect(slot.of(app.container.read(appSettingsProvider)), none);
        expect(answers(slot.keys).providerId, google.id);
      }

      await notifier.setProviders(const []);
      expect(answers(defaultRole), none);
    });

    test("a pick is judged again when the catalog lands", () async {
      start();
      await notifier.upsertProvider(google);
      const speaker = (providerId: "google", modelId: "gemini-3-flash");
      await notifier.setVoiceModel(voiceSpeechSlot, speaker);
      expect(answers(voiceSpeechSlot.keys), speaker);

      seedCatalog([
        const ModelOption(
          providerId: "google",
          modelId: "gemini-3-flash",
          label: "",
        ),
      ]);
      expect(answers(voiceSpeechSlot.keys), (
        providerId: "google",
        modelId: "gemini-3.8-flash-lite-tts",
      ));
    });

    test("a pick and an Off stand while providers come and go", () async {
      start(voiceModels: {amy});
      await notifier.upsertProvider(google);
      await notifier.setVoiceModel(voiceSpeechSlot, onDevice(amy));
      await notifier.setVoiceModel(voiceLiveSlot, modelOff);

      await notifier.upsertProvider(openAi);
      await notifier.setProviders([openAi]);

      expect(held(voiceSpeechSlot.keys), onDevice(amy));
      expect(answers(voiceSpeechSlot.keys), onDevice(amy));
      expect(held(voiceLiveSlot.keys), modelOff);
      expect(answers(voiceLiveSlot.keys), none);
    });

    test("an Apple device's model titles chats until a provider can", () async {
      start(appleFm: const AppleFm(AppleFmProbe("ok")));
      expect(answers(titleRole).providerId, appleProviderId);
      // It answers nothing longer.
      expect(answers(defaultRole), none);
      expect(answers(memoryRole), none);

      await notifier.upsertProvider(testProvider);
      expect(answers(titleRole).providerId, testProviderId);
    });

    test("a pick passed by is kept for when its model is back", () async {
      start();
      await notifier.upsertProvider(google);
      final pick = onDevice(amy);
      await notifier.setVoiceModel(voiceSpeechSlot, pick);
      expect(answers(voiceSpeechSlot.keys).providerId, google.id);

      await notifier.setShowCommandChips(false);
      expect(voiceSpeechSlot.of(AppSettings.load(app.config)), pick);
    });

    for (final (what, gone) in [
      ("an on-device model that is gone", onDevice("gone")),
      ("a provider not configured", (providerId: "removed", modelId: "x")),
    ]) {
      test("a saved pick on $what comes to Automatic", () async {
        app = TestApp.create(config: memoryConfig());
        addTearDown(app.dispose);
        final s = AppSettings(llmProviders: [google]);
        for (final slot in modelRoles.slots) {
          slot.assign(s, gone);
        }
        voiceLiveSlot.assign(s, modelOff);
        await app.seedSettings(s);
        for (final slot in modelRoles.slots) {
          final off = slot == voiceLiveSlot;
          expect(shown(slot.keys), off ? modelOff : none);
          expect(answers(slot.keys).providerId, off ? null : google.id);
        }
      });
    }

    test("a downloaded voice comes before the system's", () {
      start(voiceModels: {amy});
      expect(answers(voiceSpeechSlot.keys), onDevice(amy));
    });

    test("editing a provider leaves it where it is listed", () async {
      start();
      await notifier.upsertProvider(testProvider);
      await notifier.upsertProvider(other);
      await notifier.upsertProvider(testProvider.copyWith(name: "Renamed"));
      expect(answers(defaultRole).providerId, testProviderId);
    });

    test("adopting a provider moves the rest along with the chat", () async {
      start();
      await notifier.upsertProvider(testProvider);
      await notifier.upsertProvider(other, adopt: true);
      expect(held(defaultRole), (providerId: other.id, modelId: null));
      expect(answers(titleRole).providerId, other.id);
    });

    test("a provider a sync replaced hands its picks over", () async {
      start();
      await notifier.upsertProvider(testProvider);
      const pick = (providerId: testProviderId, modelId: "claude-sonnet-4");
      await notifier.edit((s) => assignRole(s, defaultRole, pick));

      await notifier.setProviders(
        [other],
        replacedBy: {testProviderId: other.id},
      );
      expect(held(defaultRole), (
        providerId: other.id,
        modelId: "claude-sonnet-4",
      ));
      expect(
        app.container.read(appSettingsProvider).providerNow(testProviderId),
        other.id,
      );
    });

    test("a removed provider's picks go back to Automatic", () async {
      start();
      await notifier.upsertProvider(testProvider);
      await notifier.upsertProvider(other);
      await notifier.edit(
        (s) => assignRole(s, defaultRole, (
          providerId: testProviderId,
          modelId: "claude-sonnet-4",
        )),
      );

      await notifier.setProviders([other]);
      expect(held(defaultRole), none);
      expect(answers(defaultRole).providerId, other.id);
    });

    test("a deleted model's picks go back to Automatic", () async {
      start(voiceModels: {amy});
      await notifier.setVoiceModel(voiceSpeechSlot, onDevice(amy));
      await notifier.forgetModel((providerId: localProviderId, modelId: amy));
      expect(held(voiceSpeechSlot.keys), none);
    });

    test("a model its provider stops listing goes back too", () async {
      start();
      await notifier.upsertProvider(testProvider);
      await notifier.edit(
        (s) => assignRole(s, defaultRole, (
          providerId: testProviderId,
          modelId: "llama-3",
        )),
      );

      // models.dev drops llama-3.
      seedCatalog([
        for (final m in testProviderModels)
          if (m.modelId != "llama-3") m,
      ]);
      await pumpEventQueue();

      expect(held(defaultRole), none);
    });

    test("a model only an endpoint's own list could name is left", () async {
      start();
      await notifier.upsertProvider(
        testProvider.copyWith(modelsEndpoint: "https://test.example/v1/models"),
      );
      await notifier.put(SettingKeys.defaultProviderId, testProviderId);
      await notifier.put(SettingKeys.defaultModelId, "loaded-elsewhere");

      seedCatalog(testProviderModels);
      await pumpEventQueue();

      expect(held(defaultRole).modelId, "loaded-elsewhere");
    });
  });
}
