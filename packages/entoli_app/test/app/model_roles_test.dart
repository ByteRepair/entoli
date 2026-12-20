import "package:entoli_app/app/settings/model_roles.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show AnthropicProvider, GoogleProvider, OpenAiProvider;
import "package:entoli_app/data/local/apple_fm.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/llm_provider.dart";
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
  );
  final anthropic = AnthropicProvider.preset.copyWith(id: "anthropic");
  final google = GoogleProvider.preset.copyWith(id: "google");
  final openAi = OpenAiProvider.preset.copyWith(id: "openai");

  group("what Automatic comes to", () {
    AppSettings settings(
      List<LlmProviderConfig> providers, [
      ModelChoice chat = none,
    ]) {
      final s = AppSettings(llmProviders: providers);
      assignRole(s, defaultRole, chat);
      return s;
    }

    ModelChoice automatic(
      AppSettings s,
      ModelRoleKeys keys, [
      DeviceModels device = const DeviceModels(),
    ]) => modelRoles.automatic(s, modelRoles.slotOf(keys), device);

    const system = (providerId: localProviderId, modelId: "system");
    final speaks = DeviceModels(own: {voiceSpeechSlot.keys: system});

    test("the chat model's provider comes before those listed ahead", () {
      final s = settings(
        [google, openAi],
        (providerId: openAi.id, modelId: "gpt-x"),
      );
      for (final keys in [titleRole, memoryRole, imageRole]) {
        expect(automatic(s, keys), (providerId: openAi.id, modelId: null));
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
        automatic(settings([google]), voiceSpeechSlot.keys, speaks).providerId,
        google.id,
      );
      expect(
        automatic(settings([anthropic]), voiceSpeechSlot.keys, speaks),
        system,
      );
    });

    test("a chat on this device keeps what it can here", () {
      const local = (providerId: localProviderId, modelId: "tiny");
      final s = settings([google], local);
      final device = DeviceModels(
        own: {voiceSpeechSlot.keys: system},
        installedText: const {"tiny"},
      );
      expect(automatic(s, titleRole, device), local);
      expect(automatic(s, voiceSpeechSlot.keys, device), system);
      // Nothing here makes images.
      expect(automatic(s, imageRole, device).providerId, google.id);
    });

    test(
      "an on-device model this device has not got falls back to Automatic",
      () {
        final s = settings([google], (providerId: google.id, modelId: null));
        assignRole(s, titleRole, (
          providerId: localProviderId,
          modelId: "gone",
        ));
        expect(
          modelRoles
              .slotOf(titleRole)
              .of(modelRoles.resolve(s, const DeviceModels())),
          (providerId: google.id, modelId: null),
        );

        assignRole(s, titleRole, (
          providerId: localProviderId,
          modelId: "tiny",
        ));
        final here = DeviceModels(installedText: const {"tiny"});
        expect(modelRoles.slotOf(titleRole).of(modelRoles.resolve(s, here)), (
          providerId: localProviderId,
          modelId: "tiny",
        ));
      },
    );

    test(
      "an on-device voice model this device has not got falls back to Automatic",
      () {
        final s = settings([google]);
        assignRole(s, voiceSpeechSlot.keys, onDevice(speechModels.first.id));
        expect(
          voiceSpeechSlot.of(modelRoles.resolve(s, const DeviceModels())),
          (providerId: google.id, modelId: null),
        );

        final here = DeviceModels(installedVoice: {speechModels.first.id});
        expect(voiceSpeechSlot.of(modelRoles.resolve(s, here)), (
          providerId: localProviderId,
          modelId: speechModels.first.id,
        ));
      },
    );

    test("the chat's own model answers where its provider suggests none", () {
      const bare = LlmProviderConfig(
        id: "bare",
        api: LlmApi.openai,
        baseUrl: "https://b.example/v1",
      );
      const chat = (providerId: "bare", modelId: "mine");
      final s = settings([google, bare], chat);
      expect(automatic(s, titleRole), chat);
      expect(automatic(s, voiceSpeechSlot.keys).providerId, google.id);
    });

    test("a role only the device can answer passes the providers by", () {
      final device = DeviceModels(
        own: {voiceRecognitionSlot.keys: system},
        ownOnly: {voiceRecognitionSlot.keys},
      );
      final s = settings([google]);
      expect(automatic(s, voiceRecognitionSlot.keys, device), system);
      // Nor is a pick carried from another device followed.
      voiceRecognitionSlot.assign(s, (providerId: google.id, modelId: null));
      expect(voiceRecognitionSlot.of(modelRoles.resolve(s, device)), system);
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

    test("a pick and an Off stand while providers come and go", () async {
      start(voiceModels: {speechModels.first.id});
      await notifier.upsertProvider(google);
      await notifier.setVoiceModel(
        voiceSpeechSlot,
        onDevice(speechModels.first.id),
      );
      await notifier.setVoiceModel(voiceLiveSlot, modelOff);

      await notifier.upsertProvider(openAi);
      await notifier.setProviders([openAi]);

      expect(held(voiceSpeechSlot.keys), onDevice(speechModels.first.id));
      expect(answers(voiceSpeechSlot.keys), onDevice(speechModels.first.id));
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

    test(
      "a saved on-device model that is gone falls back to the provider",
      () async {
        app = TestApp.create(config: memoryConfig());
        addTearDown(app.dispose);
        final s = AppSettings(llmProviders: [google]);
        for (final slot in modelRoles.slots) {
          assignRole(s, slot.keys, onDevice("gone"));
        }
        await app.seedSettings(s);
        for (final slot in modelRoles.slots) {
          expect(held(slot.keys), none);
          expect(answers(slot.keys), (providerId: google.id, modelId: null));
        }
      },
    );

    test("a downloaded voice comes before the system's", () {
      start(voiceModels: {speechModels.first.id});
      expect(answers(voiceSpeechSlot.keys), onDevice(speechModels.first.id));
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
      start(voiceModels: {speechModels.first.id});
      await notifier.setVoiceModel(
        voiceSpeechSlot,
        onDevice(speechModels.first.id),
      );
      await notifier.forgetModel((
        providerId: localProviderId,
        modelId: speechModels.first.id,
      ));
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
