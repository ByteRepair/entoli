import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/local_model.dart" show localProviderId;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show GoogleProvider;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/voice/talk_style.dart";
import "package:entoli_app/app/voice/voice_models.dart";
import "package:entoli_app/app/voice/voice_slots.dart";

import "../harness.dart";

const bothEngines = NativeVoiceEngines(recognition: true, speech: true);

void main() {
  group("the Android native default", () {
    test("voice mode is ready with nothing downloaded", () async {
      final app = TestApp.create(nativeVoice: bothEngines);
      addTearDown(app.dispose);
      expect(app.container.read(voiceReadyProvider), isTrue);
      expect(app.container.read(speechReadyProvider), isTrue);
    });

    test("the picks default to the Android-system sentinels", () async {
      final app = TestApp.create(nativeVoice: bothEngines);
      addTearDown(app.dispose);
      final settings = app.container.read(resolvedSettingsProvider);
      expect(voiceRecognitionSlot.of(settings).modelId, nativeRecognition.id);
      expect(voiceSpeechSlot.of(settings).modelId, nativeSpeech.id);
    });

    test("a settings file naming a sherpa model is left as it is", () async {
      final app = TestApp.create(
        nativeVoice: bothEngines,
        voiceModels: const {"piper-en_US-amy"},
      );
      addTearDown(app.dispose);
      await app.seedSettings(
        AppSettings(
          voiceSpeechProviderId: localProviderId,
          voiceSpeechModelId: "piper-en_US-amy",
        ),
      );
      // Reloading the notifier re-runs `build`, which is where the default is
      // filled. The recognition half stays null (the settings file did not
      // name one), the speech half stays as seeded.
      app.container.invalidate(appSettingsProvider);
      final settings = app.container.read(resolvedSettingsProvider);
      expect(voiceSpeechSlot.of(settings).modelId, "piper-en_US-amy");
      expect(voiceRecognitionSlot.of(settings).modelId, nativeRecognition.id);
      expect(
        voiceSpeechSlot.of(app.container.read(appSettingsProvider)).modelId,
        "piper-en_US-amy",
      );
    });

    test("a provider's Default is left as it is", () async {
      final app = TestApp.create(nativeVoice: bothEngines);
      addTearDown(app.dispose);
      await app.seedSettings(
        AppSettings(
          llmProviders: [GoogleProvider.preset.copyWith(id: "google")],
          voiceSpeechProviderId: "google",
        ),
      );
      app.container.invalidate(appSettingsProvider);
      final settings = app.container.read(resolvedSettingsProvider);
      // The engine's name is no model of the provider's: it comes to the
      // provider's own.
      expect(voiceSpeechSlot.of(settings), (
        providerId: "google",
        modelId: GoogleProvider(GoogleProvider.preset).speechModel,
      ));
    });

    test("the default is not written to disk", () async {
      final app = TestApp.create(nativeVoice: bothEngines);
      addTearDown(app.dispose);
      // Read the settings so the default is materialised, then check the file
      // is empty — the defaulting is in-memory only.
      app.container.read(appSettingsProvider);
      expect(app.config.documents.read(app.config.settingsFile), isNull);
    });
  });

  group("a device missing an engine", () {
    test("nothing is picked for the half it cannot do", () async {
      final app = TestApp.create(
        nativeVoice: const NativeVoiceEngines(recognition: false, speech: true),
      );
      addTearDown(app.dispose);
      final settings = app.container.read(resolvedSettingsProvider);
      expect(voiceSpeechSlot.of(settings).modelId, nativeSpeech.id);
      // No recognition service installed — a phone with no Google apps on it.
      // Defaulting it to the sentinel would be a pick that fails when pressed.
      expect(voiceRecognitionSlot.of(settings).modelId, isNull);
    });

    test(
      "half an engine reads a message out but does not open voice mode",
      () async {
        final app = TestApp.create(
          nativeVoice: const NativeVoiceEngines(
            recognition: false,
            speech: true,
          ),
        );
        addTearDown(app.dispose);
        expect(app.container.read(speechReadyProvider), isTrue);
        expect(app.container.read(voiceReadyProvider), isFalse);
      },
    );

    test("with neither, nothing is picked and nothing is offered", () async {
      final app = TestApp.create(nativeVoice: NativeVoiceEngines.none);
      addTearDown(app.dispose);
      final settings = app.container.read(resolvedSettingsProvider);
      expect(voiceRecognitionSlot.of(settings).modelId, isNull);
      expect(voiceSpeechSlot.of(settings).modelId, isNull);
      expect(app.container.read(speechReadyProvider), isFalse);
      // The default nativeVoice is none too: off Android, voice mode is not
      // ready with nothing downloaded.
      final plain = TestApp.create();
      addTearDown(plain.dispose);
      expect(plain.container.read(voiceReadyProvider), isFalse);
      expect(plain.container.read(speechReadyProvider), isFalse);
    });

    test(
      "a sentinel already in the settings file is not honoured either",
      () async {
        final app = TestApp.create(
          nativeVoice: const NativeVoiceEngines(
            recognition: true,
            speech: false,
          ),
        );
        addTearDown(app.dispose);
        await app.seedSettings(
          AppSettings(
            voiceSpeechProviderId: localProviderId,
            voiceSpeechModelId: nativeSpeech.id,
          ),
        );
        app.container.invalidate(appSettingsProvider);
        // Pinned by hand, or carried from a phone that had a synthesiser. Either
        // way there is nothing here to say it with — which is also the desktop's
        // answer to a phone-carried file: read-aloud stays unoffered.
        expect(app.container.read(speechReadyProvider), isFalse);

        final desktop = TestApp.create();
        addTearDown(desktop.dispose);
        await desktop.seedSettings(
          AppSettings(
            voiceSpeechProviderId: localProviderId,
            voiceSpeechModelId: nativeSpeech.id,
          ),
        );
        desktop.container.invalidate(appSettingsProvider);
        expect(desktop.container.read(speechReadyProvider), isFalse);
      },
    );
  });
}
