import "package:entoli_app/app/voice/voice_slots.dart"
    show voiceRecognitionSlot;
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show OllamaCloudProvider;
import "package:entoli_app/data/sync/sync_hub.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/paired_device_page.dart";
import "package:entoli_app/ui/settings/paired_device_settings_page.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/sync/data_merge.dart" show WireFields;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

/// A paired device's settings, reached from Settings > Sync > its page: the
/// same rows at its origin, written to it and not to this device.
void main() {
  late TestApp app;
  late SyncHub hub;
  late FakeDeviceRegistry registry;

  tearDown(() async {
    await hub.dispose();
    app.dispose();
  });

  /// Opens Laptop's page, with what its replica holds here and the pair
  /// syncing its settings unless [syncs] is false.
  Future<void> openLaptopPage(
    WidgetTester tester, {
    Map<Setting, Object?> held = const {},
    bool syncs = true,
  }) async {
    useWindow(tester, const Size(1000, 2000));
    registry = FakeDeviceRegistry([testPairedDevice("d1", name: "Laptop")]);
    hub = await testSyncHub(devices: registry);
    await hub.ensureReady();
    if (syncs) {
      await io(
        tester,
        () => hub.settingsSync.choose("d1", hub.settingsSync.selfId),
      );
    }
    app = TestApp.create(hub: hub);
    await pumpSettings(tester, app, SettingsCategory.sync);
    await settleIo(tester);
    if (held.isNotEmpty) {
      await io(
        tester,
        () => app.container
            .read(appDataProvider)
            .update(
              SettingAddress.app(SettingsOrigin.device("d1")),
              change: (doc) => doc.setAll(held),
            ),
      );
    }
    await scrollTo(tester, find.text("Laptop"));
    await tester.tap(find.text("Laptop"));
    await settleIo(tester);
    expect(find.byType(PairedDevicePage), findsOneWidget);
  }

  /// [openLaptopPage], then its settings.
  Future<void> openLaptop(
    WidgetTester tester, {
    Map<Setting, Object?> held = const {},
  }) async {
    await openLaptopPage(tester, held: held);
    await tester.tap(find.text("Settings"));
    await settleIo(tester);
    expect(find.byType(PairedDeviceSettingsPage), findsOneWidget);
  }

  testWidgets("its settings stay closed while the pair does not sync them", (
    tester,
  ) async {
    await openLaptopPage(tester, syncs: false);

    expect(
      find.text("Shown once this device and Laptop sync their settings."),
      findsOneWidget,
    );
    await tester.tap(find.text("Settings"));
    await settleIo(tester);
    expect(find.byType(PairedDeviceSettingsPage), findsNothing);
  });

  Future<void> openLlm(WidgetTester tester) async {
    await tester.tap(find.text("LLMs"));
    await settleIo(tester);
  }

  /// Total Context, shown as [shown], set to 2M on the LLM page.
  Future<void> setTotalContext(WidgetTester tester, String shown) async {
    await openLlm(tester);
    await scrollTo(tester, find.text("Total Context"));
    await tester.tap(find.text(shown));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      "2000000",
    );
    await tester.tap(find.text("Save"));
  }

  testWidgets("shows the device's own Total Context, not this one's", (
    tester,
  ) async {
    await openLaptop(tester, held: {SettingKeys.totalContext: 1000000});
    expect(app.container.read(appSettingsProvider).totalContext, 400000);

    await openLlm(tester);
    await scrollTo(tester, find.text("Total Context"));

    expect(find.text("1000k tokens"), findsOneWidget);
    expect(find.text("400k tokens"), findsNothing);
  });

  testWidgets("a setting the device keeps to itself is greyed", (tester) async {
    await openLaptop(tester, held: {SettingKeys.approveMode: ApproveMode.ask});
    await openLlm(tester);
    await scrollTo(tester, find.text("Running commands"));

    // approveMode is thisDevice: drawn with what the device holds, only that
    // device can change it.
    final approve = tester.widget<DropdownButtonFormField<ApproveMode?>>(
      find.byType(DropdownButtonFormField<ApproveMode?>),
    );
    expect(approve.onChanged, isNull);

    // Total Context is everyDevice: live here.
    await scrollTo(tester, find.text("Auto-compact"));
    final compact = tester.widget<Switch>(
      find.descendant(
        of: find.ancestor(
          of: find.text("Summarize long conversations"),
          matching: find.byType(ListTile),
        ),
        matching: find.byType(Switch),
      ),
    );
    expect(compact.onChanged, isNotNull);
  });

  testWidgets("a key that stays on its device is not drawn", (tester) async {
    // Held, so it is not the advanced filter that leaves it out.
    await openLaptop(
      tester,
      held: {
        SettingKeys.environment: {"A": "b"},
      },
    );
    await tester.tap(find.text("General"));
    await settleIo(tester);
    await scrollTo(tester, find.text("Delete chats after"));

    // environment never leaves its device; the section beside it is shared.
    expect(find.text("Delete chats after"), findsOneWidget);
    expect(find.text("Environment"), findsNothing);
  });

  testWidgets("a change the device is not here to take says so", (
    tester,
  ) async {
    await openLaptop(tester, held: {SettingKeys.totalContext: 500000});
    // As `app_root` binds it.
    app.container.read(appDataProvider).remoteWriter = hub;
    await setTotalContext(tester, "500k tokens");
    await tester.pump();

    // Named as the user knows it, and not as a crash.
    expect(find.textContaining("Laptop (d1) is not connected"), findsOneWidget);
    expect(find.textContaining("Bad state"), findsNothing);
    // The copy kept here still says what the device last said.
    expect(
      app.container
          .read(settingsRepoProvider)
          .appAt(SettingsOrigin.device("d1"))
          .totalContext,
      500000,
    );
    await settleIo(tester);
    expect(app.container.read(appSettingsProvider).totalContext, 400000);
  });

  testWidgets("a change on its page is sent to that device", (tester) async {
    await openLaptop(tester, held: {SettingKeys.totalContext: 500000});
    final data = app.container.read(appDataProvider);
    final sent = <(SettingAddress, WireFields)>[];
    data
      ..connect("d1")
      ..remoteWriter = _Writer(sent);
    await setTotalContext(tester, "500k tokens");
    await settleIo(tester);

    expect(sent, hasLength(1));
    final (at, fields) = sent.single;
    expect(at, const SettingAddress.app(SettingsOrigin.device("d1")));
    // The write carries the stamp the page read the key at, so the owner can
    // refuse it if that key has moved since.
    expect(fields, {
      SettingKeys.totalContext.key: {"v": 2000000, "at": isA<int>()},
    });
    // Nothing of this device's own settings moved.
    expect(app.container.read(appSettingsProvider).totalContext, 400000);
  });

  testWidgets("its LLM page reads its providers with their presets' defaults", (
    tester,
  ) async {
    // An entry stores the default models of the day it was added; the page
    // shows what this release's preset says, as its own page would.
    final stale = OllamaCloudProvider.preset.copyWith(
      id: "ollama",
      defaultModelId: "glm-4.6",
    );
    await openLaptop(
      tester,
      held: {
        SettingKeys.llmProviders: [stale],
      },
    );
    await openLlm(tester);
    final preset = OllamaCloudProvider.preset.defaultModelId!;
    await scrollTo(tester, find.text("Using $preset"));

    expect(find.text("Using $preset"), findsOneWidget);
    expect(find.text("Using glm-4.6"), findsNothing);
  });

  test("its model settings resolve with the preset's defaults too", () async {
    hub = await testSyncHub();
    app = TestApp.create(hub: hub);
    final origin = SettingsOrigin.device("d1");
    final stale = OllamaCloudProvider.preset.copyWith(
      id: "ollama",
      defaultModelId: "glm-4.6",
      defaultLightModelId: "nemotron-3-nano:30b",
    );
    await app.container
        .read(appDataProvider)
        .update(
          SettingAddress.app(origin),
          change: (doc) => doc.setAll({
            SettingKeys.llmProviders: [stale],
          }),
        );

    final resolved = app.container.read(resolvedSettingsAtProvider(origin));
    expect(resolved.defaultModelId, OllamaCloudProvider.preset.defaultModelId);
    expect(
      resolved.titleModelId,
      OllamaCloudProvider.preset.defaultLightModelId,
    );
    // This device's own settings are its own.
    expect(app.container.read(appSettingsProvider).llmProviders, isEmpty);
  });

  test("its models are not cut by this device's voice", () async {
    // This device's engines cut utterances where a paired device's may not:
    // that is its own microphone pipeline, and nothing synced says otherwise.
    hub = await testSyncHub();
    app = TestApp.create(hub: hub, voice: FakeVoice(hasModelCatalog: false));
    expect(app.container.read(deviceModelsProvider).cutsUtterances, isFalse);
    const config = LlmProviderConfig(
      id: "gpu",
      api: LlmApi.openai,
      baseUrl: "http://gpu.local:8000/v1",
    );
    await app.container
        .read(appDataProvider)
        .update(
          SettingAddress.app(SettingsOrigin.device("d1")),
          change: (doc) => doc.setAll({
            SettingKeys.llmProviders: [config],
          }),
        );

    final remote = app.container.read(
      deviceModelsAtProvider(SettingsOrigin.device("d1")),
    );
    expect(
      remote.model(modelRoles.slotOf(voiceRecognitionSlot.keys), (
        providerId: "gpu",
        modelId: "whisper-1",
      )),
      isNotNull,
    );
  });
}

/// The owner's answer to a write sent to it: accepted, and recorded.
class _Writer implements RemoteWriter {
  _Writer(this.calls);

  final List<(SettingAddress, WireFields)> calls;

  @override
  Future<String?> writeRemote(SettingAddress at, WireFields fields) async {
    calls.add((at, fields));
    return null;
  }

  @override
  String named(String deviceId) => deviceId;
}
