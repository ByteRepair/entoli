import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:entoli_app/data/sync/cloud/cloud_signal.dart";
import "package:entoli_app/data/sync/cloud/cloud_dialer.dart";
import "package:entoli_app/data/sync/cloud/cloud_sync.dart";
import "package:entoli_app/data/sync/cloud/device_card.dart";
import "package:entoli_app/data/sync/crypto.dart";
import "package:entoli_app/data/sync/file_devices.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:fake_async/fake_async.dart";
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
    phone = await _Device.create(FakeCloudBoard.onPhone(board), "iPhone");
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
      final filed = (await mac.registry.byId(phone.id))!;
      expect(filed.name, "iPhone");
      expect(PairedDevice.fromJson(filed.toJson()).viaCloud, isTrue);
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
      final card = DeviceCard.read(
        DeviceCard.noteOf(phone.id),
        board.notes[DeviceCard.noteOf(phone.id)]!,
        mac.crypto,
      );
      await mac.registry.setPairingSecret(phone.id, "by hand");
      await mac.registry.add(card!.device);

      await mac.cloud.refresh();

      expect(await mac.registry.pairingSecret(phone.id), "by hand");
    });

    test("a card older than a month is passed over", () async {
      board.notes[DeviceCard.noteOf(phone.id)] = DeviceCard.write(
        phone.crypto,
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
        DeviceCard.read(DeviceCard.noteOf(phone.id), forged, mac.crypto),
        isNull,
      );
    });

    test("a card from before protocol 16 is passed over", () async {
      await phone.cloud.refresh();
      final theirCard =
          jsonDecode(board.notes[DeviceCard.noteOf(phone.id)]!)
              as Map<String, dynamic>;

      expect(
        DeviceCard.read(
          DeviceCard.noteOf(phone.id),
          jsonEncode({
            ...theirCard,
            "signature": base64Encode(
              phone.crypto.sign(
                Uint8List.fromList([
                  ...utf8.encode("entoli-cloud-card-v1"),
                  ...base64Decode(theirCard["exchangeKey"] as String),
                ]),
              ),
            ),
          }),
          mac.crypto,
        ),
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
    Future<String> dial(_Device from, _Device to) =>
        from.cloud.exchange(to.id, "offer", check: () {});

    test("an offer is answered", () async {
      await meet();

      expect(await dial(phone, mac), "answer to offer");
      expect(mac.offers, [phone.id]);
    });

    test("a device that sleeps is left so, unless it is to be woken", () async {
      await meet();

      expect(phone.cloud.canReach(mac.id, wakes: false), isTrue);
      expect(mac.cloud.canReach(phone.id, wakes: false), isFalse);
      expect(mac.cloud.canReach(phone.id, wakes: true), isTrue);
    });

    test("a device with no card, or with it switched off, is not", () async {
      await meet();
      expect(mac.cloud.canReach("another", wakes: true), isFalse);

      mac.enabled = false;
      expect(mac.cloud.canReach(phone.id, wakes: true), isFalse);
    });

    test("a device silent just now rests until the app is reopened", () async {
      final gone = await SyncIdentity.load(FakeSecretStore());
      board.notes[DeviceCard.noteOf(gone.id)] = DeviceCard.write(
        await testCrypto(gone),
        name: "Other Mac",
        sleeps: false,
        day: DateTime.now(),
      );
      await mac.cloud.refresh();
      expect(mac.cloud.canReach(gone.id, wakes: false), isTrue);

      fakeAsync((time) {
        mac.cloud.exchange(gone.id, "offer", check: () {}).ignore();
        time.elapse(CloudSignal.life);
      });
      expect(mac.cloud.canReach(gone.id, wakes: false), isFalse);

      await mac.cloud.reopened();
      expect(mac.cloud.canReach(gone.id, wakes: false), isTrue);
    });

    test("a dial called off leaves nothing on the board", () async {
      final dialer = CloudDialer(
        board: board,
        selfId: "mac",
        onOffer: (_) async {},
        poll: Duration.zero,
      );

      await expectLater(
        dialer.exchange(
          "phone",
          "offer",
          check: () => throw StateError("called off"),
        ),
        throwsStateError,
      );
      await board.cleared;

      expect(board.notes, isEmpty);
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

  test("devices connecting at once are all filed", () async {
    final config = tempConfig();
    Directory(config.syncDir).createSync();
    final registry = FileDeviceRegistry(config, FakeSecretStore());
    final ids = ["a", "b", "c"];

    await Future.wait([
      for (final id in ids) ...[
        registry.add(testPairedDevice(id, name: id)),
        registry.setPairingSecret(id, "secret of $id"),
        registry.markSeen(id, addresses: ["$id:1"]),
      ],
    ]);

    for (final id in ids) {
      expect((await registry.byId(id))?.addresses, ["$id:1"]);
      expect(await registry.pairingSecret(id), "secret of $id");
    }
  });
}

/// A device on the board, which answers every offer.
class _Device {
  _Device(FakeCloudBoard board, this.identity, this.crypto, String name) {
    cloud = CloudSync(
      board: board,
      crypto: crypto,
      registry: registry,
      enabled: () => enabled,
      deviceName: () => name,
      onPaired: () async => pairings++,
      onOffer: (offer) async {
        offers.add(offer.deviceId);
        await offer.reply("answer to ${offer.sdp}");
      },
    );
  }

  static Future<_Device> create(FakeCloudBoard board, String name) async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    return _Device(board, identity, await testCrypto(identity), name);
  }

  final SyncIdentity identity;
  final SyncCrypto crypto;
  final registry = FakeDeviceRegistry();
  late final CloudSync cloud;
  bool enabled = true;
  int pairings = 0;
  final offers = <String>[];

  String get id => identity.id;
}
