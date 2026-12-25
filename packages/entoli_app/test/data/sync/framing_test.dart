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

Future<Handshake> handshake({String name = "a", String secret = psk}) async {
  final crypto = await testCrypto(await SyncIdentity.load(FakeSecretStore()));
  addTearDown(crypto.dispose);
  return Handshake(crypto, pairingSecret: secret, name: name);
}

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

/// The secretstream layer over wired channels: that order, authentication and
/// chunking still hold when several sends are in flight.
void main() {
  Future<(SecureChannel, SecureChannel)> connected() {
    final links = loopbackPair();
    return openBoth(links.$1, links.$2);
  }

  test("both ends show the same codes, and another secret another", () async {
    Future<String?> codesWith(String secret) async {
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
      expect(a.sas, b.sas);
      return a.sas;
    }

    final ours = await codesWith(psk);
    final theirs = await codesWith(encodeLinkBytes(List.filled(32, 7)));
    expect(ours, isNotNull);
    expect(ours, isNot(theirs));
    expect(ours, matches(RegExp(r"^[0-9A-Z]{4}-[0-9A-Z]{4}$")));
  });

  test("a malformed pairing secret is refused", () async {
    final links = loopbackPair();
    final a = await handshake(name: "a", secret: "");
    final b = await handshake(name: "b", secret: "");
    await expectLater(
      Future.wait([
        a.run(links.$1, initiator: true, reader: ChannelReader(links.$1)),
        b.run(links.$2, initiator: false, reader: ChannelReader(links.$2)),
      ]),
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
          jsonEncode({
            "v": SyncIdentity.protocolVersion,
            "role": "j",
            "id": SyncIdentity.idOf(pk),
            "pk": base64Encode(pk),
            "eph": base64Encode(List.filled(32, 9)),
            "name": "x",
            "sig": base64Encode(sig),
          }),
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
    final joined = (await handshake()).run(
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
    expect(
      () => Handshake.parse(jsonEncode(note..["v"] = 99)),
      throwsA(
        isA<ProtocolMismatchException>().having(
          (e) => e.message,
          "message",
          contains("please update"),
        ),
      ),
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
        jsonEncode({
          "v": SyncIdentity.protocolVersion,
          "role": "i",
          "id": victim.id,
          "pk": attacker.publicKeyB64,
          "eph": base64Encode(List.filled(32, 9)),
          "name": "x",
        }),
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
    final (a, b) = await connected();
    addTearDown(a.close);
    b.listen();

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

  test("a binary message arrives whole, as one message", () async {
    final (a, b) = await connected();
    addTearDown(a.close);
    b.listen();

    final read = b.incoming.take(2).toList();
    final small = Uint8List.fromList(utf8.encode("raw"));
    final big = Uint8List(200000);
    await a.sendBinary(small);
    await a.sendBinary(big);

    final got = await read;
    expect(got.first, small);
    expect(got.last, big);
  });

  test("a tampered frame fails authentication", () async {
    final (a, b, script) = await scripted();
    addTearDown(a.close);
    b.listen();

    final failed = expectLater(
      b.incoming,
      emitsError(isA<FrameAuthenticationException>()),
    );
    // The first post-handshake frame is the header, the second a cipher
    // message: flip a bit in the second.
    var seen = 0;
    script.onFrame = (frame) {
      seen++;
      if (seen == 2) {
        final copy = Uint8List.fromList(frame);
        copy[copy.length - 1] ^= 0xff;
        return [copy];
      }
      return [frame];
    };
    unawaited(a.sendJson({"n": 1}).catchError((_) {}));

    await failed;
    // Closing after the failure still tears the channel down.
    await a.close();
  });

  test("a replayed frame fails authentication", () async {
    final (a, b, script) = await scripted();
    addTearDown(a.close);
    b.listen();

    final failed = expectLater(
      b.incoming,
      emitsInOrder([
        isA<Uint8List>(),
        emitsError(isA<FrameAuthenticationException>()),
      ]),
    );
    var seen = 0;
    script.onFrame = (frame) {
      seen++;
      return seen == 2 ? [frame, frame] : [frame];
    };
    unawaited(a.sendJson({"n": 1}).catchError((_) {}));

    await failed;
  });

  test("two frames delivered out of order fail authentication", () async {
    final (a, b, script) = await scripted();
    addTearDown(a.close);
    b.listen();

    final failed = expectLater(
      b.incoming,
      emitsError(isA<FrameAuthenticationException>()),
    );
    Uint8List? held;
    var seen = 0;
    script.onFrame = (frame) {
      seen++;
      if (seen == 2) {
        held = frame;
        return const [];
      }
      if (seen == 3) {
        final first = held!;
        held = null;
        return [frame, first];
      }
      return [frame];
    };
    unawaited(a.sendJson({"n": 1}).catchError((_) {}));
    unawaited(a.sendJson({"n": 2}).catchError((_) {}));

    await failed;
  });

  test("closing with a send in flight fails only that send", () async {
    final (a, b) = await connected();
    addTearDown(b.close);
    b.listen();

    final inFlight = a.sendJson({"n": 1});
    await a.close();

    await expectLater(inFlight, throwsA(anything));
    await expectLater(a.sendJson({"n": 2}), throwsA(isA<StateError>()));
    await a.close();
  });
}

/// Two ends of one channel where the writer's frames pass through a script
/// that can drop, alter or reorder them after the handshake.
Future<(SecureChannel, SecureChannel, _Script)> scripted() async {
  final links = loopbackPair();
  final script = _Script();
  final writer = _Scripted(links.$1, script);
  final (a, b) = await openBoth(writer, links.$2);
  return (a, b, script);
}

class _Script {
  List<Uint8List> Function(Uint8List frame)? onFrame;
}

class _Scripted implements ByteChannel {
  _Scripted(this._inner, this._script);

  final LoopbackChannel _inner;
  final _Script _script;

  @override
  Stream<Uint8List> get incoming => _inner.incoming;

  @override
  Future<void> send(Uint8List bytes) async {
    final forwarded = _script.onFrame?.call(bytes) ?? [bytes];
    for (final frame in forwarded) {
      await _inner.send(frame);
    }
  }

  @override
  Future<void> close() => _inner.close();
}
