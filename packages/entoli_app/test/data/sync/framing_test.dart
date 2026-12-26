import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/link_bytes.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_app/data/sync/framing.dart";
import "package:entoli_app/data/sync/handshake.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";

const psk = "cGFpcmluZy1zZWNyZXQtZm9yLWEtdGVzdA";

Future<Handshake> handshake({
  String name = "a",
  String secret = psk,
  int? version,
  int? minVersion,
}) async => Handshake(
  await testCrypto(await SyncIdentity.load(FakeSecretStore())),
  pairingSecret: secret,
  name: name,
  version: version,
  minVersion: minVersion,
);

/// Both ends of one encrypted channel over [a] and [b], handshaken for real.
Future<(SecureChannel, SecureChannel)> openBoth(
  ByteChannel a,
  ByteChannel b,
) async {
  final both = await Future.wait([
    SecureChannel.open(
      a,
      handshake: await handshake(name: "a"),
      initiator: true,
    ),
    SecureChannel.open(
      b,
      handshake: await handshake(name: "b"),
      initiator: false,
    ),
  ]);
  return (both[0], both[1]);
}

/// A hello as a peer would send it, over whatever keys the test gives it.
Map<String, Object?> peerHello({
  required String role,
  required String id,
  required String pk,
  String? sig,
}) => {
  "v": SyncIdentity.protocolVersion,
  "role": role,
  "id": id,
  "pk": pk,
  "eph": base64Encode(List.filled(32, 9)),
  "name": "x",
  "sig": ?sig,
};

/// The secretstream layer over wired channels: that order, authentication and
/// chunking still hold when several sends are in flight.
void main() {
  Future<(SecureChannel, SecureChannel)> connected() {
    final links = loopbackPair();
    return openBoth(links.$1, links.$2);
  }

  /// Both ends open, with [b] reading what [a] sends, closed when the test
  /// ends.
  Future<(SecureChannel, SecureChannel)> listening() async {
    final (a, b) = await connected();
    addTearDown(a.close);
    b.listen();
    return (a, b);
  }

  /// Both ends of one handshake over a fresh pair of channels.
  Future<(Handshake, Handshake)> exchange(String secret) async {
    final links = loopbackPair();
    final a = await handshake(name: "a", secret: secret);
    final b = await handshake(name: "b", secret: secret);
    final keys = await Future.wait([
      a.run(links.$1, initiator: true, reader: ChannelReader(links.$1)),
      b.run(links.$2, initiator: false, reader: ChannelReader(links.$2)),
    ]);
    for (final k in keys) {
      k.dispose();
    }
    return (a, b);
  }

  test("both ends show the same codes, and another secret another", () async {
    Future<String?> sasWith(String secret) async {
      final (a, b) = await exchange(secret);
      expect(a.sas, b.sas);
      return a.sas;
    }

    final ours = await sasWith(psk);
    expect(ours, matches(RegExp(r"^[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$")));
    expect(await sasWith(encodeLinkBytes(List.filled(32, 7))), isNot(ours));
  });

  test("a malformed pairing secret is refused", () async {
    await expectLater(
      exchange(""),
      throwsA(
        isA<HandshakeException>().having(
          (e) => e.message,
          "message",
          "pairing secret is malformed",
        ),
      ),
    );
  });

  test("a malformed peer key or signature is refused", () async {
    Future<String> refusal({
      required List<int> pk,
      required List<int> sig,
    }) async {
      final links = loopbackPair();
      final initiator = await handshake(name: "a");
      final run = initiator.run(
        links.$1,
        initiator: true,
        reader: ChannelReader(links.$1),
      );
      // Read the initiator's hello, then answer as a broken peer.
      final peer = ChannelReader(links.$2);
      await peer.next();
      await links.$2.send(
        utf8.encode(
          jsonEncode(
            peerHello(
              role: "j",
              id: SyncIdentity.idOf(pk),
              pk: base64Encode(pk),
              sig: base64Encode(sig),
            ),
          ),
        ),
      );
      try {
        await run;
        return "no refusal";
      } on HandshakeException catch (e) {
        return e.message;
      }
    }

    expect(
      await refusal(pk: List.filled(20, 1), sig: List.filled(64, 1)),
      "peer key is malformed",
    );
    expect(
      await refusal(pk: List.filled(32, 1), sig: List.filled(5, 1)),
      "joiner signature invalid",
    );
  });

  test("a different protocol version is refused, and told so", () async {
    final links = loopbackPair();
    final told = ChannelReader(links.$1);
    final local = await handshake();
    final joined = local.run(
      links.$2,
      initiator: false,
      reader: ChannelReader(links.$2),
    );
    // A future build: the version, and a shape this one has never seen.
    await links.$1.send(utf8.encode(jsonEncode({"v": 99, "role": "i"})));

    await expectLater(joined, throwsA(isA<ProtocolMismatchException>()));
    final note =
        jsonDecode(utf8.decode(await told.next())) as Map<String, dynamic>;
    expect(note["v"], SyncIdentity.protocolVersion);
    expect(note["min"], SyncIdentity.minProtocolVersion);
    expect(
      () => local.parse(jsonEncode({"v": 99, "min": 99, "role": "i"})),
      throwsA(
        isA<ProtocolMismatchException>().having(
          (e) => e.message,
          "message",
          contains("please update"),
        ),
      ),
    );
  });

  test("two builds use the highest version both speak", () async {
    Future<int?> agreed(Handshake a, Handshake b) async {
      final links = loopbackPair();
      final keys = await Future.wait([
        a.run(links.$1, initiator: true, reader: ChannelReader(links.$1)),
        b.run(links.$2, initiator: false, reader: ChannelReader(links.$2)),
      ]);
      for (final k in keys) {
        k.dispose();
      }
      expect(a.agreedVersion, b.agreedVersion);
      return a.agreedVersion;
    }

    // A build that speaks 16..17 with one still on 16: both use 16.
    expect(
      await agreed(
        await handshake(version: 17, minVersion: 16),
        await handshake(version: 16, minVersion: 16),
      ),
      16,
    );
    // Two that both speak the newer one use it.
    expect(
      await agreed(
        await handshake(version: 17, minVersion: 16),
        await handshake(version: 17, minVersion: 16),
      ),
      17,
    );

    // A mismatch names the range this side actually offered.
    final strict = await handshake(version: 18, minVersion: 17);
    expect(
      () => strict.parse(
        jsonEncode({
          "v": SyncIdentity.protocolVersion,
          "min": SyncIdentity.protocolVersion,
          "role": "i",
          "id": "x",
          "pk": "x",
          "eph": "x",
        }),
      ),
      throwsA(
        isA<ProtocolMismatchException>().having(
          (e) => e.message,
          "message",
          contains("this one speaks 17-18, the other 16"),
        ),
      ),
    );
  });

  test("ranges that do not meet are a mismatch", () async {
    final links = loopbackPair();
    final a = await handshake(version: 18, minVersion: 17);
    final b = await handshake(version: 16, minVersion: 16);

    await expectLater(
      Future.wait([
        a.run(links.$1, initiator: true, reader: ChannelReader(links.$1)),
        b.run(links.$2, initiator: false, reader: ChannelReader(links.$2)),
      ]),
      throwsA(isA<ProtocolMismatchException>()),
    );
  });

  test("a peer claiming an id its key does not stand for is refused", () async {
    final links = loopbackPair();
    final victim = await SyncIdentity.load(FakeSecretStore());
    final attacker = await SyncIdentity.load(FakeSecretStore());
    final joined = (await handshake()).run(
      links.$2,
      initiator: false,
      reader: ChannelReader(links.$2),
    );
    await links.$1.send(
      utf8.encode(
        jsonEncode(
          peerHello(role: "i", id: victim.id, pk: attacker.publicKeyB64),
        ),
      ),
    );

    await expectLater(
      joined,
      throwsA(
        isA<HandshakeException>().having(
          (e) => e.message,
          "message",
          "peer id does not match its key",
        ),
      ),
    );
  });

  test("sends in flight at once stay whole, and in order", () async {
    final (a, b) = await listening();

    // Not awaited between, as the hub sends: the producers are chained, so
    // several sends in flight at once reach the wire in the order they were
    // handed over.
    final read = b.jsonIncoming.take(50).toList();
    for (var i = 0; i < 50; i++) {
      unawaited(a.sendJson({"n": i}));
    }

    expect((await read).map((m) => m["n"]), List.generate(50, (i) => i));
  });

  test("a message past one piece goes in pieces and arrives whole", () async {
    final links = loopbackPair();
    final sizes = <int>[];
    links.$1.watchSends(sizes.add);
    final (a, b) = await openBoth(links.$1, links.$2);
    addTearDown(a.close);
    b.listen();
    sizes.clear();

    final read = b.jsonIncoming.take(2).toList();
    unawaited(a.sendJson({"big": "x" * 200000}));
    unawaited(a.sendJson({"small": 1}));

    final got = await read;
    expect(got.first["big"], "x" * 200000);
    expect(got.last["small"], 1);
    expect(sizes.length, greaterThan(4));
    expect(sizes.every((size) => size <= 64 * 1024), isTrue);
  });

  test(
    "a tampered, replayed or reordered frame fails authentication",
    () async {
      /// Runs one send from [a] to [b] whose second post-handshake frame — the
      /// first cipher message, the first being the header — leaves the writer
      /// as [twist] says it does. [delivers] is a twist that leaves the
      /// message itself intact, so it arrives before the frame that does not.
      Future<void> refused(
        List<Uint8List> Function(Uint8List) twist, {
        bool delivers = false,
      }) async {
        final (a, b, script) = await scripted();
        addTearDown(a.close);
        b.listen();

        final failed = expectLater(
          b.incoming,
          emitsInOrder([
            if (delivers) isA<Uint8List>(),
            emitsError(isA<FrameAuthenticationException>()),
            emitsDone,
          ]),
        );
        var seen = 0;
        script.onFrame = (frame) => ++seen == 2 ? twist(frame) : [frame];
        unawaited(a.sendJson({"n": 1}).catchError((_) {}));

        await failed;
      }

      await refused((frame) {
        final copy = Uint8List.fromList(frame);
        copy[copy.length - 1] ^= 0xff;
        return [copy];
      });
      await refused((frame) => [frame, frame], delivers: true);

      // Two sends, the first cipher message held back until the second is out.
      final (a, b, script) = await scripted();
      addTearDown(a.close);
      b.listen();
      final failed = expectLater(
        b.incoming,
        emitsInOrder([
          emitsError(isA<FrameAuthenticationException>()),
          emitsDone,
        ]),
      );
      Uint8List? held;
      var seen = 0;
      script.onFrame = (frame) {
        if (++seen == 2) {
          held = frame;
          return const [];
        }
        return seen == 3 ? [frame, held!] : [frame];
      };
      unawaited(a.sendJson({"n": 1}).catchError((_) {}));
      unawaited(a.sendJson({"n": 2}).catchError((_) {}));

      await failed;
    },
  );

  test("closing with a send in flight fails only that send", () async {
    final (a, b) = await listening();

    final inFlight = a.sendJson({"n": 1});
    await a.close();

    await expectLater(inFlight, throwsA(isA<StateError>()));
    await expectLater(a.sendJson({"n": 2}), throwsA(isA<StateError>()));
    await b.close();
  });
}

/// Both ends of one channel where the writer's frames pass through a script
/// that can drop, alter or reorder them after the handshake.
Future<(SecureChannel, SecureChannel, _Scripted)> scripted() async {
  final links = loopbackPair();
  final writer = _Scripted(links.$1);
  final (a, b) = await openBoth(writer, links.$2);
  return (a, b, writer);
}

class _Scripted implements ByteChannel {
  _Scripted(this._inner);

  final LoopbackChannel _inner;

  /// What each frame goes out as. Unset, every frame goes as it is.
  List<Uint8List> Function(Uint8List frame)? onFrame;

  @override
  Stream<Uint8List> get incoming => _inner.incoming;

  @override
  Future<void> send(Uint8List bytes) async {
    for (final frame in onFrame?.call(bytes) ?? [bytes]) {
      await _inner.send(frame);
    }
  }

  @override
  Future<void> close() => _inner.close();
}
