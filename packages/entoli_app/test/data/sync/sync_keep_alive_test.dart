import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/data/sync/sync_keep_alive.dart";
import "package:entoli_app/data/sync/sync_hub.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";

import "../../fakes.dart";
import "../../harness.dart";

void main() {
  late SyncHub hub;
  late FakeBackgroundWork work;
  late SyncKeepAlive keepAlive;
  late bool setting;

  setUp(() async {
    hub = await testSyncHub();
    work = FakeBackgroundWork();
    setting = true;
    keepAlive = SyncKeepAlive(hub, work, keepAlive: () => setting);
  });

  tearDown(() async {
    keepAlive.dispose();
    await hub.dispose();
  });

  /// Marks a paired device online, with an offline entry beside it.
  void connected(String id, String name, PeerStatus status) {
    hub.peers.value = {
      "gone": PeerState(
        deviceId: "gone",
        name: "Offline Device",
        status: PeerStatus.offline,
      ),
      id: PeerState(deviceId: id, name: name, status: status),
    };
  }

  test("a peer that is not offline holds the service, by name", () async {
    connected("d1", "Laptop", PeerStatus.online);
    expect(work.synced.single, isNotNull);
    expect(work.synced.single!.names, ["Laptop"]);

    // The dial, too: connecting is part of what has to be covered.
    connected("d2", "Phone", PeerStatus.connecting);
    expect(work.synced, hasLength(2));
    expect(work.synced.last, isNotNull);
  });

  test("going offline releases the hold", () async {
    connected("d1", "Laptop", PeerStatus.online);

    connected("d1", "Laptop", PeerStatus.offline);

    expect(work.synced.last, isNull);
  });

  test("the setting off is the same answer as nobody connected", () async {
    setting = false;
    connected("d1", "Laptop", PeerStatus.online);

    expect(work.synced, everyElement(isNull));
  });

  test("the switch off mid-connection releases at once", () async {
    connected("d1", "Laptop", PeerStatus.online);
    expect(work.synced.last, isNotNull);

    setting = false;
    await keepAlive.refresh();

    expect(work.synced.last, isNull);
  });

  test("an unchanged connected set does not cross the channel again", () async {
    connected("d1", "Laptop", PeerStatus.online);
    expect(work.synced, hasLength(1));

    // A status churn that leaves the connected set as it was.
    connected("d1", "Laptop", PeerStatus.online);
    expect(work.synced, hasLength(1));
  });

  test("the notification's Disconnect closes every connected peer", () async {
    connected("d1", "Laptop", PeerStatus.online);

    work.stop(BackgroundJob.sync);
    await pumpEventQueue();

    expect(hub.peers.value["d1"]!.status, PeerStatus.disconnected);
    // And that is what releases the service: the emptied list.
    expect(work.synced.last, isNull);
  });

  group("the setting", () {
    test("survives save and load, and off writes nothing", () async {
      final config = tempConfig("sync_keep_alive_test_");
      final settings = SettingsRepo(AppData(config));
      const at = SettingAddress.app(SettingsOrigin.here);
      await settings.write(SettingKeys.syncKeepAlive, true, at);
      expect(settings.appAt(SettingsOrigin.here).syncKeepAlive, isTrue);

      // Written only when on; a file that predates the switch gets the off
      // default.
      final json =
          jsonDecode(File(config.settingsFile).readAsStringSync())
              as Map<String, dynamic>;
      expect(json.containsKey("syncKeepAlive"), isTrue);

      await settings.write(SettingKeys.syncKeepAlive, null, at);
      expect(settings.appAt(SettingsOrigin.here).syncKeepAlive, isFalse);
      final quiet =
          jsonDecode(File(config.settingsFile).readAsStringSync())
              as Map<String, dynamic>;
      expect(quiet.containsKey("syncKeepAlive"), isFalse);
    });
  });
}
