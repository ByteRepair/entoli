import "package:entoli_app/data/sync/settings_ledger.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

class _NoLedger implements SettingsLedger {
  @override
  Future<SettingsPairState> read(String peerId) async =>
      SettingsPairState.fromJson(null);

  @override
  Future<void> write(String peerId, SettingsPairState state) async {}

  @override
  Future<void> forget(String peerId) async {}
}

/// Counts the offers asked for outside the store's watch: no driver is bound,
/// so a document change asks for none here.
class _CountingSync extends SettingsSync {
  _CountingSync()
    : super(
        selfId: "A",
        ledger: _NoLedger(),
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

  test("a key alone asks for an offer", () async {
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
}
