import "dart:convert";
import "dart:io";

import "package:agent_chat/data/sync/cloud/cloud_signal.dart";
import "package:agent_chat/data/sync/cloud/cloud_sync.dart";
import "package:agent_chat/data/sync/cloud/device_card.dart";
import "package:agent_chat/data/sync/file_devices.dart";
import "package:agent_chat/data/sync/signaling/lan_signaler.dart"
    show SignalingException;
import "package:entoli_core/model/sync/identity.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart";

void main() {
  late FakeCloudBoard board;
  late _Device mac;
  late _Device phone;

  setUp(() async {
    board = FakeCloudBoard();
    mac = await _Device.create(board, "Mac");
    phone = await _Device.create(board, "iPhone", sleeps: true);
  });

  Future<void> meet() async {
    await mac.cloud.refresh();
    await phone.cloud.refresh();
    await mac.cloud.refresh();
  }

  group("pairing", () {
    test("two devices pair with a secret the board never holds", () async {
      await meet();

      final secret = await mac.registry.pairingSecret(phone.id);
      expect(secret, isNotNull);
      expect(await phone.registry.pairingSecret(mac.id), secret);
      expect((await mac.registry.byId(phone.id))?.name, "iPhone");
      expect(mac.pairings, 1);
      expect(board.notes.values.join(), isNot(contains(secret)));
    });

    test("a device unpaired here stays so", () async {
      await meet();
      await mac.registry.remove(phone.id);

      await mac.cloud.refresh();

      expect(await mac.registry.byId(phone.id), isNull);
    });

    test("a pair that has a secret keeps it", () async {
      await phone.cloud.refresh();
      final card = await DeviceCard.read(
        DeviceCard.noteOf(phone.id),
        board.notes[DeviceCard.noteOf(phone.id)]!,
      );
      await mac.registry.setPairingSecret(phone.id, "by hand");
      await mac.registry.add(card!.device);

      await mac.cloud.refresh();

      expect(await mac.registry.pairingSecret(phone.id), "by hand");
    });

    test("a card older than a month is passed over", () async {
      board.notes[DeviceCard.noteOf(phone.id)] = await DeviceCard.write(
        phone.identity,
        name: "iPhone",
        sleeps: true,
        day: DateTime.now().subtract(const Duration(days: 40)),
      );

      await mac.cloud.refresh();

      expect(await mac.registry.list(), isEmpty);
    });

    test("a card under a key its device did not sign is passed over", () async {
      await phone.cloud.refresh();
      await mac.cloud.refresh();
      final theirs = jsonDecode(board.notes[DeviceCard.noteOf(phone.id)]!);
      final ours = jsonDecode(board.notes[DeviceCard.noteOf(mac.id)]!);
      final forged = jsonEncode({
        ...theirs as Map,
        "exchangeKey": (ours as Map)["exchangeKey"],
      });

      expect(
        await DeviceCard.read(DeviceCard.noteOf(phone.id), forged),
        isNull,
      );
    });
  });

  test("a card is put up once, not on every look", () async {
    await mac.cloud.refresh();
    final posts = board.posts;

    await mac.cloud.refresh();

    expect(board.posts, posts);
  });

  test("switched off, it puts nothing up", () async {
    mac.enabled = false;
    await mac.cloud.refresh();
    expect(board.notes, isEmpty);
  });

  test("switched off, its card comes down", () async {
    await mac.cloud.refresh();
    mac.enabled = false;
    await mac.cloud.refresh();
    expect(board.notes, isEmpty);
  });

  group("dialling", () {
    Future<String> dial(
      _Device from,
      _Device to, {
      bool wake = false,
      void Function()? check,
    }) => from.cloud.exchange(
      to.id,
      offer: () async => "offer",
      wake: wake,
      check: check ?? () {},
    );

    test("an offer is answered", () async {
      await meet();

      expect(await dial(phone, mac), "answer to offer");
      expect(mac.offers, [phone.id]);
    });

    test("a device asleep is left so, unless it is to be woken", () async {
      await meet();

      await expectLater(dial(mac, phone), throwsA(isA<SignalingException>()));
      expect(phone.offers, isEmpty);

      expect(await dial(mac, phone, wake: true), "answer to offer");
    });

    test("a dial called off leaves nothing on the board", () async {
      await meet();
      mac.enabled = false;

      await expectLater(
        dial(phone, mac, check: () => throw StateError("called off")),
        throwsStateError,
      );
      await board.cleared;

      expect(board.notes.keys, isNot(contains(startsWith("offer/"))));
    });

    test("an offer left behind is cleared, not answered", () async {
      await meet();
      final left = jsonDecode(CloudSignal(id: "old", sdp: "offer").encode());
      final note = "offer/${mac.id}/${phone.id}";
      board.notes[note] = jsonEncode({
        ...left as Map,
        "sentAt": DateTime.utc(2026).toIso8601String(),
      });

      await mac.cloud.refresh();
      await board.cleared;

      expect(mac.offers, isEmpty);
      expect(board.notes, isNot(contains(note)));
    });
  });

  test("an unpaired device is remembered until it is paired again", () async {
    final config = tempConfig();
    Directory(config.syncDir).createSync();
    final registry = FileDeviceRegistry(config, FakeSecretStore());
    await meet();
    final device = (await mac.registry.byId(phone.id))!;

    await registry.add(device);
    await registry.remove(device.id);
    expect(await registry.unpaired(), {device.id});

    await registry.add(device);
    expect(await registry.unpaired(), isEmpty);
  });
}

/// A device on the board, which answers every offer.
class _Device {
  _Device(FakeCloudBoard board, this.identity, String name, bool sleeps) {
    cloud = CloudSync(
      board: board,
      identity: identity,
      registry: registry,
      enabled: () => enabled,
      deviceName: () => name,
      sleeps: sleeps,
      onPaired: () async => pairings++,
      onOffer: (offer) async {
        offers.add(offer.deviceId);
        await offer.reply("answer to ${offer.sdp}");
      },
      poll: Duration.zero,
    );
  }

  static Future<_Device> create(
    FakeCloudBoard board,
    String name, {
    bool sleeps = false,
  }) async =>
      _Device(board, await SyncIdentity.load(FakeSecretStore()), name, sleeps);

  final SyncIdentity identity;
  final registry = FakeDeviceRegistry();
  late final CloudSync cloud;
  bool enabled = true;
  int pairings = 0;
  final offers = <String>[];

  String get id => identity.id;
}
