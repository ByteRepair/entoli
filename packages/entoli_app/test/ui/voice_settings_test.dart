import "dart:convert";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/models.dart" show modelOff;
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show GoogleProvider;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/voice/talk_style.dart";
import "package:entoli_app/app/voice/voice_models.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ModelHost;
import "package:entoli_core/agent/llm/providers/openai.dart";
import "package:entoli_app/ui/widgets/catalog.dart";
import "package:entoli_app/ui/settings/voice_settings.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  Future<void> pick(
    WidgetTester tester, {
    String? recognition,
    String? speech,
  }) => io(tester, () async {
    final settings = app.container.read(appSettingsProvider.notifier);
    if (recognition != null) {
      await settings.setVoiceModel(voiceRecognitionSlot, onDevice(recognition));
    }
    if (speech != null) {
      await settings.setVoiceModel(voiceSpeechSlot, onDevice(speech));
    }
  });

  Future<void> pumpVoice(WidgetTester tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.voice);
  }

  /// The downloads are On-device's: Voice only picks.
  Future<void> pumpOnDevice(WidgetTester tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.onDevice);
  }

  /// Expands TinyASR's pack group and returns its heading tile.
  Future<Finder> expandTinyAsr(WidgetTester tester) async {
    await scrollTo(tester, find.text("TinyASR"));
    final group = find.ancestor(
      of: find.text("TinyASR"),
      matching: find.byType(CatalogTile),
    );
    await tester.tap(
      find.descendant(of: group, matching: find.byTooltip("Show languages")),
    );
    await tester.pumpAndSettle();
    return group;
  }

  /// What a voice picker's catalog offers, on-device and provider alike.
  Future<List<String>> offered(WidgetTester tester, String field) async {
    await openModelCatalog(
      tester,
      field: find.widgetWithText(LabelledField, field),
    );
    final labels = catalogLabels(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    return labels;
  }

  /// The dropdown under the Voice field.
  Finder voiceDropdown<T>() => find.descendant(
    of: find.widgetWithText(LabelledField, "Voice"),
    matching: find.byType(DropdownButtonFormField<T>),
  );

  testWidgets("the page shows only the models the picked way uses", (
    tester,
  ) async {
    app = TestApp.create();
    await pumpVoice(tester);

    // Taking turns, until another way is picked.
    expect(find.text("Recognition model"), findsOneWidget);
    expect(find.text("Talks with you"), findsNothing);
    expect(find.text("Hears and answers you"), findsNothing);

    await tester.tap(find.text("A conversation"));
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(find.text("Talks with you"), findsOneWidget);
    expect(find.text("Recognition model"), findsOneWidget);

    await tester.tap(find.text("Realtime"));
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(
      app.container.read(appSettingsProvider).voiceStyle,
      VoiceStyle.realtime,
    );
    expect(find.text("Hears and answers you"), findsOneWidget);
    // Still there for reading a message out; what hears is the same model.
    expect(find.text("Read aloud"), findsOneWidget);
    expect(find.text("Speech model"), findsOneWidget);
    expect(find.text("Recognition model"), findsNothing);
  });

  testWidgets("TinyASR is one group; its packs are a click away", (
    tester,
  ) async {
    app = TestApp.create();
    await pumpOnDevice(tester);
    await scrollTo(tester, find.text("TinyASR"));

    final group = find.ancestor(
      of: find.text("TinyASR"),
      matching: find.byType(CatalogTile),
    );
    expect(group, findsOneWidget);
    expect(
      find.descendant(of: group, matching: find.text("Apache-2.0")),
      findsOneWidget,
    );
    expect(
      find.descendant(of: group, matching: find.text("38 language packs")),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: group,
        matching: find.textContaining("Hears one of its languages"),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: group, matching: find.byTooltip("Download")),
      findsNothing,
    );
    // Collapsed: no pack rows.
    expect(find.text("Français, Deutsch"), findsNothing);

    await tester.tap(
      find.descendant(of: group, matching: find.byTooltip("Show languages")),
    );
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text("Français, Deutsch"));
    expect(find.text("Français, Deutsch"), findsOneWidget);
    expect(find.textContaining("fr-de · "), findsOneWidget);
  });

  testWidgets("a build without TinyASR offers only its installed packs", (
    tester,
  ) async {
    app = TestApp.create(
      voiceEngines: sherpaEngines,
      voiceModels: {"tinyasr-el"},
    );
    await pumpOnDevice(tester);
    await scrollTo(tester, find.text("TinyASR"));

    final group = find.ancestor(
      of: find.text("TinyASR"),
      matching: find.byType(CatalogTile),
    );
    expect(group, findsOneWidget);
    await expandTinyAsr(tester);
    await scrollTo(tester, find.text("Ελληνικά"));
    expect(find.text("Ελληνικά"), findsOneWidget);
    await scrollTo(tester, find.text("Whisper small"));
    expect(find.text("አማርኛ"), findsNothing);
  });

  testWidgets("a build without TinyASR hides the group with no pack in", (
    tester,
  ) async {
    app = TestApp.create(voiceEngines: sherpaEngines);
    await pumpOnDevice(tester);
    await scrollTo(tester, find.text("Whisper small"));
    expect(find.text("TinyASR"), findsNothing);
  });

  test("a build without TinyASR neither defaults to nor offers a pack", () {
    app = TestApp.create(
      voiceEngines: sherpaEngines,
      voiceModels: {tinyAsrPacks.first.id, "whisper-tiny"},
    );
    final onDevice = app.container.read(onDeviceModelsProvider);
    expect(onDevice.transcriptionModel, "whisper-tiny");
    final offered = onDevice
        .offered(ModelCatalog.empty, ModelHost.resolving())
        .map((m) => m.ref.modelId);
    expect(offered, isNot(contains(tinyAsrModelId)));
    expect(offered, isNot(contains(tinyAsrPacks.first.id)));
  });

  test("a catalog model is the default over one the catalog dropped", () {
    app = TestApp.create(voiceModels: {"whisper-tiny", "whisper-small"});
    final onDevice = app.container.read(onDeviceModelsProvider);
    expect(onDevice.transcriptionModel, "whisper-small");
  });

  test(
    "among dropped models the default is the best, not the first by name",
    () {
      app = TestApp.create(voiceModels: {"moonshine-tiny-en", "whisper-base"});
      final onDevice = app.container.read(onDeviceModelsProvider);
      expect(onDevice.transcriptionModel, "whisper-base");
    },
  );

  testWidgets("downloading one puts it on the list of what can be picked", (
    tester,
  ) async {
    app = TestApp.create();
    await pumpOnDevice(tester);
    final pack = tinyAsrPacks.first;
    await expandTinyAsr(tester);
    final row = find.ancestor(
      of: find.textContaining(pack.pack),
      matching: find.byType(CatalogTile),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip("Download")),
    );
    await settleIo(tester);

    expect(app.container.read(installedVoiceModelsProvider), contains(pack.id));
    expect(
      find.descendant(of: row, matching: find.byTooltip("Delete")),
      findsOneWidget,
    );
    expect(
      app.container.read(onDeviceModelsProvider).transcriptionModel,
      tinyAsrModelId,
    );
  });

  testWidgets(
    "the pickers offer what is downloaded and say so when nothing is",
    (tester) async {
      app = TestApp.create();
      await pumpVoice(tester);
      await openModelCatalog(
        tester,
        field: find.widgetWithText(LabelledField, "Recognition model"),
      );
      expect(find.text("No transcription models"), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Unmounted first: a container disposed under its widgets leaves their
      // autoDispose providers on a timer nothing flushes.
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      app = TestApp.create(voiceModels: const {"whisper-tiny"});
      await pumpVoice(tester);
      expect(
        await offered(tester, "Recognition model"),
        contains("On-device · whisper-tiny"),
      );
      expect(
        await offered(tester, "Speech model"),
        isNot(contains("On-device · whisper-tiny")),
      );
    },
  );

  testWidgets(
    "a provider's speech model is picked beside the device's, with a voice name",
    (tester) async {
      app = TestApp.create(voiceModels: const {"piper-en_US-amy"});
      ModelCatalog.notifier.value = ModelCatalog.parse(
        jsonEncode({
          testProviderId: {
            "models": {
              "tts-x": {
                "modalities": {
                  "input": ["text"],
                  "output": ["audio"],
                },
              },
            },
          },
        }),
      );
      addTearDown(() => ModelCatalog.notifier.value = ModelCatalog.empty);
      await io(tester, () => app.seedProviders(const [testProvider]));
      await pumpVoice(tester);

      expect(
        await offered(tester, "Speech model"),
        containsAll(["On-device · piper-en_US-amy", "Test · tts-x"]),
      );
      await pickModel(
        tester,
        "Test · tts-x",
        field: find.widgetWithText(LabelledField, "Speech model"),
      );

      final settings = app.container.read(appSettingsProvider);
      expect(voiceSpeechSlot.of(settings), (
        providerId: testProviderId,
        modelId: "tts-x",
      ));
      expect(app.container.read(speechReadyProvider), isTrue);
      // A provider's voice is named, not numbered.
      expect(find.text("Voice 1"), findsNothing);
      expect(find.text("None sent"), findsOneWidget);

      await tester.tap(find.byIcon(Icons.play_circle_outline));
      await tester.pumpAndSettle();
      expect(app.voice.speakingWith, isA<SpeakThrough>());
      // The backend's model, which can run; the settings' own only looks.
      expect(app.backend.resolved, [
        (providerId: testProviderId, modelId: "tts-x"),
      ]);
    },
  );

  testWidgets("Realtime's voice has a preview, read by its provider", (
    tester,
  ) async {
    app = TestApp.create();
    await io(
      tester,
      () => app.seedProviders([GoogleProvider.preset.copyWith(id: "google")]),
    );
    final settings = app.container.read(appSettingsProvider.notifier);
    await io(
      tester,
      () => settings.setVoiceModel(voiceLiveSlot, (
        providerId: "google",
        modelId: null,
      )),
    );
    await io(tester, () => settings.setVoiceModel(voiceSpeechSlot, modelOff));
    await pumpVoice(tester);
    await tester.tap(find.text("Realtime"));
    await tester.pumpAndSettle();
    await settleIo(tester);

    // The voice it answers in, with no speech model picked for read aloud.
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();
    expect(app.voice.speakingWith, isA<SpeakThrough>());
    expect(app.backend.resolved.single.providerId, "google");
  });

  testWidgets("a voice its provider cannot sample says so", (tester) async {
    app = TestApp.create();
    await io(
      tester,
      () => app.seedProviders([OpenAiProvider.preset.copyWith(id: "openai")]),
    );
    final settings = app.container.read(appSettingsProvider.notifier);
    await io(
      tester,
      () => settings.setVoiceModel(voiceLiveSlot, (
        providerId: "openai",
        modelId: null,
      )),
    );
    await pumpVoice(tester);
    await tester.tap(find.text("Realtime"));
    await tester.pumpAndSettle();
    await settleIo(tester);

    expect(
      find.byTooltip("This provider has no speech model to read a sample with"),
      findsOneWidget,
    );
  });

  testWidgets("a provider's voices are a list, the first picked until one is", (
    tester,
  ) async {
    app = TestApp.create();
    await io(
      tester,
      () => app.seedProviders([GoogleProvider.preset.copyWith(id: "google")]),
    );
    await io(
      tester,
      () => app.container.read(appSettingsProvider.notifier).setVoiceModel(
        voiceSpeechSlot,
        (providerId: "google", modelId: null),
      ),
    );
    await pumpVoice(tester);

    // Its Default is the model it suggests, and reads as one.
    expect(
      find.textContaining("Default (gemini-3.8-flash-lite-tts)"),
      findsOneWidget,
    );
    expect(app.container.read(speechReadyProvider), isTrue);
    expect(find.text("None sent"), findsNothing);
    final voices = voiceDropdown<String?>();
    expect(
      find.descendant(of: voices, matching: find.text("Kore")),
      findsOneWidget,
    );

    await tester.tap(voices);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Puck").last);
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(app.container.read(appSettingsProvider).voiceSpeechVoice, "Puck");
  });

  testWidgets("deleting the model that was picked unpicks it", (tester) async {
    app = TestApp.create(voiceModels: const {"whisper-small"});
    await pick(tester, recognition: "whisper-small");
    await pumpOnDevice(tester);
    await scrollTo(tester, find.text("Whisper small"));

    final row = find.ancestor(
      of: find.text("Whisper small"),
      matching: find.byType(CatalogTile),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip("Delete")),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    // A delete is the unpick's settings write, then the erase, then the rescan
    // that turns the row back into a download.
    final download = find.descendant(
      of: row,
      matching: find.byTooltip("Download"),
    );
    await pumpUntil(tester, download);
    expect(download, findsOneWidget);

    // Left picked it would be voice mode failing to start with nothing to say
    // why.
    expect(
      voiceRecognitionSlot.of(app.container.read(appSettingsProvider)).modelId,
      isNull,
    );
    expect(app.voiceModels.deleted, ["whisper-small"]);
  });

  testWidgets("deleting the last TinyASR pack unpicks the model", (
    tester,
  ) async {
    final pack = tinyAsrPacks.first;
    app = TestApp.create(voiceModels: {pack.id});
    await pick(tester, recognition: tinyAsrModelId);
    await pumpOnDevice(tester);
    await expandTinyAsr(tester);
    final row = find.ancestor(
      of: find.textContaining(pack.pack),
      matching: find.byType(CatalogTile),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip("Delete")),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    final download = find.descendant(
      of: row,
      matching: find.byTooltip("Download"),
    );
    await pumpUntil(tester, download);
    expect(download, findsOneWidget);
    expect(
      voiceRecognitionSlot.of(app.container.read(appSettingsProvider)).modelId,
      isNull,
    );
    expect(app.voiceModels.deleted, [pack.id]);
  });

  testWidgets("deleting the last TinyASR pack deletes the shared tinylid too", (
    tester,
  ) async {
    final pack = tinyAsrPacks.first;
    app = TestApp.create(voiceModels: {tinyAsrModelId, pack.id});
    await pumpOnDevice(tester);
    await expandTinyAsr(tester);
    final row = find.ancestor(
      of: find.textContaining(pack.pack),
      matching: find.byType(CatalogTile),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip("Delete")),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    await pumpUntil(
      tester,
      find.descendant(of: row, matching: find.byTooltip("Download")),
    );
    expect(app.voiceModels.deleted, [pack.id, tinyAsrModelId]);
  });

  testWidgets("a dropped model is listed only while it is downloaded", (
    tester,
  ) async {
    app = TestApp.create(voiceModels: const {"whisper-tiny"});
    await pumpOnDevice(tester);
    await scrollTo(tester, find.text("Whisper tiny"));
    expect(find.text("Whisper base"), findsNothing);

    final row = find.ancestor(
      of: find.text("Whisper tiny"),
      matching: find.byType(CatalogTile),
    );
    expect(
      find.descendant(
        of: row,
        matching: find.textContaining("No longer offered"),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip("Delete")),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    await settleIo(tester);
    expect(find.text("Whisper tiny"), findsNothing);
    expect(app.voiceModels.deleted, ["whisper-tiny"]);
  });

  /// Scoped to the section: the categories panel has a tile called Voice too.
  Finder voicePicker() => find.descendant(
    of: find.byType(VoiceSettings),
    matching: find.text("Voice"),
  );

  testWidgets("a model with one voice still has the field", (tester) async {
    app = TestApp.create(voiceModels: const {"piper-en_US-amy"});
    await pick(tester, speech: "piper-en_US-amy");
    await pumpVoice(tester);

    // A list of one, so picking a model does not also change the page's fields.
    expect(voicePicker(), findsOneWidget);
    expect(find.text("Voice 1"), findsOneWidget);
    expect(find.text("Voice 2"), findsNothing);
  });

  testWidgets("a model that names its voices offers those names", (
    tester,
  ) async {
    app = TestApp.create(voiceModels: const {"kitten-nano-en"});
    await pick(tester, speech: "kitten-nano-en");
    await pumpVoice(tester);

    expect(find.text("Jasper"), findsOneWidget);
    expect(find.text("Voice 1"), findsNothing);

    final voices = voiceDropdown<int?>();
    await tester.tap(voices);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Kiki").last);
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(app.container.read(appSettingsProvider).voiceSpeaker, 7);
  });

  testWidgets("starting muted is offered, and off until it is asked for", (
    tester,
  ) async {
    app = TestApp.create(voiceModels: const {"whisper-tiny"});
    await pick(tester, recognition: "whisper-tiny");
    await pumpVoice(tester);

    final toggle = settingSwitch("Start voice mode muted");
    await scrollTo(tester, toggle);
    expect(app.container.read(appSettingsProvider).voiceStartsMuted, isFalse);

    await tester.tap(toggle);
    await settleIo(tester);
    expect(app.container.read(appSettingsProvider).voiceStartsMuted, isTrue);
  });

  testWidgets("the preview reads one line in the voice picked", (tester) async {
    app = TestApp.create(voiceModels: const {"piper-en_US-amy"});
    await pick(tester, speech: "piper-en_US-amy");
    await pumpVoice(tester);

    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();

    expect(app.voice.session!.spoken.join(" "), contains("how are you"));
    // No microphone: this is a preview of a voice, not voice mode.
    expect(app.voice.listeningWith, isNull);
    expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
  });

  testWidgets("a pick that is not downloaded has no voice to preview", (
    tester,
  ) async {
    app = TestApp.create();
    await pick(tester, speech: "piper-en_US-amy");
    await pumpVoice(tester);

    expect(buttonTipped("Hear this voice"), findsNothing);
  });

  group("on Android", () {
    /// An Android: the catalog and the system engines beside it, [hears] and
    /// [speaks] as which of them the device has.
    Future<void> pumpAndroid(
      WidgetTester tester, {
      bool hears = true,
      bool speaks = true,
    }) async {
      app = TestApp.create(
        voice: FakeVoice(),
        nativeVoice: NativeVoiceEngines(recognition: hears, speech: speaks),
      );
      await pumpVoice(tester);
    }

    testWidgets("the system engines answer, beside what is downloaded", (
      tester,
    ) async {
      await pumpAndroid(tester);

      expect(find.text("Automatic (On-device)"), findsNWidgets(2));
      expect(find.text("Using Android system"), findsNWidgets(2));
      expect(
        await offered(tester, "Recognition model"),
        contains("On-device · android-recognition"),
      );
      // With both engines there is nothing to explain above them.
      expect(find.textContaining("This device has nothing to"), findsNothing);
    });

    testWidgets("a picker's reset goes back to Automatic", (tester) async {
      await pumpAndroid(tester);
      final settings = app.container.read(appSettingsProvider.notifier);
      await io(tester, () => settings.setVoiceModel(voiceSpeechSlot, modelOff));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip("Reset to Automatic (On-device)"));
      await settleIo(tester);

      expect(voiceSpeechSlot.of(app.container.read(appSettingsProvider)), (
        providerId: null,
        modelId: null,
      ));
    });

    testWidgets("an unset recognizer is named as the setting it is", (
      tester,
    ) async {
      await pumpAndroid(tester, hears: false);

      // Downloaded but never set as the system's voice-input service reads as
      // not installed.
      expect(find.textContaining("voice-input service"), findsOneWidget);
      expect(find.textContaining("Settings > On-device"), findsOneWidget);
      expect(find.textContaining("FUTO Voice Input"), findsOneWidget);
    });

    testWidgets("a missing synthesiser is named, with somewhere to get one", (
      tester,
    ) async {
      await pumpAndroid(tester, speaks: false);

      expect(find.textContaining("nothing to speak with"), findsOneWidget);
      final link = find.textContaining("RHVoice");
      expect(link, findsOneWidget);
      // The half it does have is not advertised as missing.
      expect(find.textContaining("FUTO Voice Input"), findsNothing);

      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(app.linkOpener.opened.single.host, "f-droid.org");
    });

    testWidgets("with neither engine both halves are named", (tester) async {
      await pumpAndroid(tester, hears: false, speaks: false);

      expect(find.textContaining("nothing to hear with"), findsOneWidget);
      expect(find.textContaining("nothing to speak with"), findsOneWidget);
      expect(find.textContaining("RHVoice"), findsOneWidget);
      expect(find.textContaining("FUTO Voice Input"), findsOneWidget);
    });

    /// An Android with both engines, its sentinels picked, and [speaks] as what
    /// the synthesiser says it can speak.
    Future<void> pumpNative(
      WidgetTester tester, {
      List<VoiceLanguage> speaks = const [],
    }) async {
      app = TestApp.create(
        voice: FakeVoice()..languages = speaks,
        nativeVoice: const NativeVoiceEngines(recognition: true, speech: true),
      );
      await pick(
        tester,
        recognition: nativeRecognition.id,
        speech: nativeSpeech.id,
      );
      await pumpVoice(tester);
    }

    testWidgets("the language is picked here, and written down", (
      tester,
    ) async {
      await pumpNative(
        tester,
        speaks: const [
          VoiceLanguage(tag: "el-GR", name: "Greek"),
          VoiceLanguage(tag: "en-GB", name: "English"),
        ],
      );

      // Nothing picked is the device's own.
      expect(app.container.read(appSettingsProvider).voiceLanguage, isNull);
      expect(find.text("Device language"), findsOneWidget);

      await tester.tap(find.widgetWithText(LabelledField, "Language"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Greek").last);
      await settleIo(tester);

      expect(app.container.read(appSettingsProvider).voiceLanguage, "el-GR");
    });

    testWidgets("TinyASR offers the installed packs' languages and Detect", (
      tester,
    ) async {
      app = TestApp.create(
        voiceModels: {tinyAsrModelId, tinyAsrPacks.first.id},
      );
      await pick(tester, recognition: tinyAsrModelId);
      await pumpVoice(tester);

      // With none picked, tinylid hears which of the installed languages is
      // spoken.
      expect(find.text("Detect"), findsOneWidget);

      await tester.tap(find.widgetWithText(LabelledField, "Language"));
      await tester.pumpAndSettle();
      final uk = TinyAsrPack.endonym("uk");
      expect(find.text(uk), findsWidgets);
      await tester.tap(find.text(uk).last);
      await settleIo(tester);

      expect(app.container.read(appSettingsProvider).voiceLanguage, "uk");
    });

    testWidgets("languages from every installed pack are offered", (
      tester,
    ) async {
      app = TestApp.create(
        voiceModels: {tinyAsrModelId, tinyAsrPacks.first.id, "tinyasr-el"},
      );
      await pick(tester, recognition: tinyAsrModelId);
      await pumpVoice(tester);

      await tester.tap(find.widgetWithText(LabelledField, "Language"));
      await tester.pumpAndSettle();
      expect(find.text("Ελληνικά"), findsWidgets);
      expect(find.text(TinyAsrPack.endonym("uk")), findsWidgets);
    });

    testWidgets("a pack with no shared tinylid is asked in the device's", (
      tester,
    ) async {
      // A pack installed before tinylid was the model's own file: nothing to
      // detect with, so the unset entry is the device's language.
      app = TestApp.create(voiceModels: {tinyAsrPacks.first.id});
      await pick(tester, recognition: tinyAsrModelId);
      await pumpVoice(tester);

      expect(find.text("Detect"), findsNothing);
      expect(find.text("Device language"), findsOneWidget);
    });

    testWidgets("a script variant the pack declares is pickable", (
      tester,
    ) async {
      app = TestApp.create(voiceModels: {tinyAsrModelId, "tinyasr-uz"});
      await pick(tester, recognition: tinyAsrModelId);
      await pumpVoice(tester);

      await tester.tap(find.widgetWithText(LabelledField, "Language"));
      await tester.pumpAndSettle();
      final cyrillic = TinyAsrPack.endonym("uz-Cyrl");
      expect(find.text(cyrillic), findsWidgets);
      await tester.tap(find.text(cyrillic).last);
      await settleIo(tester);

      expect(app.container.read(appSettingsProvider).voiceLanguage, "uz-Cyrl");
    });

    testWidgets("a device that names no languages is offered no field", (
      tester,
    ) async {
      // A picker holding only "the device's own" is a control that cannot be
      // used to say anything.
      await pumpNative(tester);

      expect(find.text("Language"), findsNothing);
    });

    testWidgets("Realtime has a language only where the system reads aloud", (
      tester,
    ) async {
      app = TestApp.create(
        voice: FakeVoice()
          ..languages = const [VoiceLanguage(tag: "el-GR", name: "Greek")],
        voiceModels: voiceModelIds,
        nativeVoice: const NativeVoiceEngines(recognition: true, speech: true),
      );
      await pick(
        tester,
        recognition: nativeRecognition.id,
        speech: nativeSpeech.id,
      );
      await pumpVoice(tester);
      await tester.tap(find.text("Realtime"));
      await settleIo(tester);
      expect(find.text("Language"), findsOneWidget);

      await pick(tester, speech: speechModels.first.id);
      await settleIo(tester);
      expect(find.text("Language"), findsNothing);

      // The system's recognizer is what hears here, so the field is its own
      // and not the downloaded voice's.
      await tester.tap(find.text("Taking turns"));
      await settleIo(tester);
      double top(String label) => tester.getTopLeft(find.text(label)).dy;
      expect(top("Language"), greaterThan(top("Recognition model")));
      expect(top("Language"), lessThan(top("Speech model")));
    });

    testWidgets("a language this device has no entry for is kept", (
      tester,
    ) async {
      // A settings file carried off another phone, naming a language this
      // device lacks.
      await pumpNative(
        tester,
        speaks: const [VoiceLanguage(tag: "en-GB", name: "English")],
      );
      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .setVoiceLanguage("el-GR"),
      );
      await settleIo(tester);

      expect(find.text("el-GR"), findsOneWidget);
    });
  });

  group("on iOS", () {
    /// An iPhone: Apple's engines are the whole of what can listen and speak,
    /// so the sentinels default into the picks.
    Future<void> pumpIos(
      WidgetTester tester, {
      List<VoiceLanguage> speaks = const [],
    }) async {
      app = TestApp.create(
        voice: FakeVoice(hasEngineInstalls: false, hasModelCatalog: false)
          ..nativePicks = (recognition: iosRecognition.id, speech: iosSpeech.id)
          ..languages = speaks,
        nativeVoice: const NativeVoiceEngines(recognition: true, speech: true),
        assistantGesture: false,
      );
      await pumpVoice(tester);
    }

    testWidgets("listening is Apple's or off; speaking takes a provider", (
      tester,
    ) async {
      await pumpIos(
        tester,
        speaks: const [VoiceLanguage(tag: "en-GB", name: "English")],
      );

      // Listening through a provider needs Silero, which iOS has not got, so
      // Apple's engine answers.
      expect(find.text("Recognition model"), findsOneWidget);
      expect(find.text("Automatic (On-device)"), findsWidgets);
      // Listening and speaking both, the engines sharing a name.
      expect(find.text("Using iOS system"), findsNWidgets(2));
      expect(find.text("Speech model"), findsOneWidget);
      expect(find.text("Whisper tiny"), findsNothing);
      expect(find.text("Android system"), findsNothing);
      expect(find.text("Assistant"), findsNothing);
      expect(find.text("Start voice mode muted"), findsOneWidget);
      expect(find.text("Language"), findsOneWidget);
      expect(find.text("Device language"), findsOneWidget);
    });

    testWidgets("no language both engines can do is no field", (tester) async {
      await pumpIos(tester);

      expect(find.text("Language"), findsNothing);
      expect(find.text("Start voice mode muted"), findsOneWidget);
    });
  });

  testWidgets(
    "a provider's models make voice mode ready where sherpa can listen",
    (tester) async {
      Future<bool> ready({required bool sherpa}) async {
        app = TestApp.create(voice: FakeVoice(hasModelCatalog: sherpa));
        await io(tester, () async {
          await app.seedProviders(const [testProvider]);
          final settings = app.container.read(appSettingsProvider.notifier);
          await settings.setVoiceModel(voiceRecognitionSlot, (
            providerId: testProviderId,
            modelId: "stt",
          ));
          await settings.setVoiceModel(voiceSpeechSlot, (
            providerId: testProviderId,
            modelId: "tts",
          ));
        });
        final speaks = app.container.read(pickedSpeechProvider);
        final hears = app.container.read(pickedRecognitionProvider);
        expect(speaks?.speaking(), isA<SpeakThrough>());
        expect(hears?.hearing() is HearThrough, sherpa);
        final ready = app.container.read(voiceReadyProvider);
        app.dispose();
        return ready;
      }

      expect(await ready(sherpa: true), isTrue);
      // iOS: nothing to cut the microphone into utterances with.
      expect(await ready(sherpa: false), isFalse);
      app = TestApp.create();
    },
  );

  testWidgets("a downloaded model has no language to pick: it is one already", (
    tester,
  ) async {
    app = TestApp.create(voiceModels: const {"piper-en_US-amy"})
      ..voice.languages = const [VoiceLanguage(tag: "el-GR", name: "Greek")];
    await pick(tester, speech: "piper-en_US-amy");
    await pumpVoice(tester);

    expect(find.text("Language"), findsNothing);
  });
}
