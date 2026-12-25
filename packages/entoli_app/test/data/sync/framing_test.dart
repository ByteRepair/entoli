import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_app/data/sync/framing.dart";
import "package:entoli_app/data/sync/handshake.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";

/// The secretstream layer over wired channels: that order, authentication and
/// chunking still hold when several sends are in flight.
void main() {
  const psk = "cGFpcmluZy1zZWNyZXQtZm9yLWEtdGVzdA";

  Future<Handshake> handshake({String name = "a"}) async => Handshake(
    await testCrypto(await SyncIdentity.load(FakeSecretStore())),
    pairingSecret: psk,
    name: name,
  );

  /// Two ends of one encrypted channel, handshaken for real.
  Future<(SecureChannel, SecureChannel)> connected() async {
    final links = loopbackPair();
    final a = SecureChannel.open(
      links.$1,
      handshake: await handshake(name: "a"),
      initiator: true,
    );
    final b = SecureChannel.open(
      links.$2,
      handshake: await handshake(name: "b"),
      initiator: false,
    );
    final both = await Future.wait([a, b]);
    return (both[0], both[1]);
  }

  test("both ends show the same codes, and another secret another", () async {
    Future<String?> codesWith(String secret) async {
      final links = loopbackPair();
      final a = Handshake(
        await testCrypto(await SyncIdentity.load(FakeSecretStore())),
        pairingSecret: secret,
        name: "a",
      );
      final b = Handshake(
        await testCrypto(await SyncIdentity.load(FakeSecretStore())),
        pairingSecret: secret,
        name: "b",
      );
      await Future.wait([
        a.run(links.$1, initiator: true, reader: ChannelReader(links.$1)),
        b.run(links.$2, initiator: false, reader: ChannelReader(links.$2)),
      ]);
      expect(a.sas, b.sas);
      return a.sas;
    }

    final ours = await codesWith(psk);
    final theirs = await codesWith(
      base64Url.encode(List.filled(32, 7)).replaceAll("=", ""),
    );
    expect(ours, isNotNull);
    expect(ours, isNot(theirs));
    expect(ours, matches(RegExp(r"^[0-9A-Z]{4}-[0-9A-Z]{4}$")));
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

    // Not awaited between, as the hub sends: overlapping seals once took the
    // same counter and nonce — a broken MAC at this end, and in ChaCha20-
    // Poly1305 the one thing a nonce must not do.
    final read = b.jsonIncoming.take(50).toList();
    for (var i = 0; i < 50; i++) {
      unawaited(a.sendJson({"n": i}));
    }

    expect((await read).map((m) => m["n"]), List.generate(50, (i) => i));
  });

  test("a message past one frame goes in pieces and arrives whole", () async {
    final links = loopbackPair();
    final sizes = <int>[];
    links.$1.watchSends(sizes.add);
    final both = await Future.wait([
      SecureChannel.open(
        links.$1,
        handshake: await handshake(name: "a"),
        initiator: true,
      ),
      SecureChannel.open(
        links.$2,
        handshake: await handshake(name: "b"),
        initiator: false,
      ),
    ]);
    final (a, b) = (both[0], both[1]);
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

  test("the type byte is authenticated with the frame", () async {
    final (a, b) = await connected();
    addTearDown(a.close);
    b.listen();

    final read = b.incoming.first;
    await a.sendBinary(Uint8List.fromList(utf8.encode("raw")));

    expect(utf8.decode(await read), "raw");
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
}

/// Two ends of one channel where the writer's frames pass through a script
/// that can drop, alter or reorder them after the handshake.
Future<(SecureChannel, SecureChannel, _Script)> scripted() async {
  final links = loopbackPair();
  final script = _Script();
  final writer = _Scripted(links.$1, script);
  final both = await Future.wait([
    SecureChannel.open(
      writer,
      handshake: Handshake(
        await testCrypto(await SyncIdentity.load(FakeSecretStore())),
        pairingSecret: "cGFpcmluZy1zZWNyZXQtZm9yLWEtdGVzdA",
        name: "a",
      ),
      initiator: true,
    ),
    SecureChannel.open(
      links.$2,
      handshake: Handshake(
        await testCrypto(await SyncIdentity.load(FakeSecretStore())),
        pairingSecret: "cGFpcmluZy1zZWNyZXQtZm9yLWEtdGVzdA",
        name: "b",
      ),
      initiator: false,
    ),
  ]);
  return (both[0], both[1], script);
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
