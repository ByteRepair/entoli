import "package:entoli_app/data/sync/settings_ledger.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";
import "../tracked_disk.dart";

/// Counts the offers asked for outside the store's watch: no driver is bound,
/// so a document change asks for none here.
class _CountingSync extends SettingsSync {
  _CountingSync()
    : super(
        selfId: "A",
        ledger: FileSettingsLedger(MemoryFileSystem(), "/sync/settings"),
        send: (_, _) async {},
        projectOf: (_) async => null,
        chatProject: (_) async => null,
        inDocumentTurn: (_, _) async => false,
        written: (_, _, _) async {},
      );

  int calls = 0;

  @override
  void changed() => calls++;
}

void main() {
  const box = LlmProviderConfig(
    id: "box",
    api: LlmApi.openai,
    baseUrl: "http://box/v1",
    name: "Box",
  );
  late TestApp app;
  late _CountingSync sync;

  setUp(() async {
    sync = _CountingSync();
    app = TestApp.create(
      overrides: [settingsSyncProvider.overrideWithValue(sync)],
    );
    await app.seedProviders([box]);
  });

  tearDown(() => app.dispose());

  AppSettingsNotifier notifier() =>
      app.container.read(appSettingsProvider.notifier);

  test("a key alone asks for one offer, the same key again none", () async {
    await notifier().upsertProvider(box, setKey: "");
    expect(sync.calls, 0, reason: "no key to clear");
    await notifier().upsertProvider(box, setKey: "sk-1");
    expect(sync.calls, 1);
    await notifier().upsertProvider(box, setKey: "sk-1");
    expect(sync.calls, 1);
  });

  test("a key with an edit leaves the offer to the store", () async {
    await notifier().upsertProvider(
      box.copyWith(name: "Renamed"),
      setKey: "sk-1",
    );
    expect(sync.calls, 0);
  });

  test("a key whose settings the disk refused is still offered", () async {
    TrackedDisk.refuseWriteTo = "settings.json";
    addTearDown(() => TrackedDisk.refuseWriteTo = null);
    await expectLater(
      notifier().upsertProvider(box.copyWith(name: "Renamed"), setKey: "sk-1"),
      throwsStateError,
    );
    expect(app.secrets.providerKey(box.id), "sk-1");
    expect(sync.calls, 1);
  });
}
