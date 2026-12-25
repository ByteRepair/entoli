import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/identity.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sodium/sodium.dart";

import "../../fakes.dart";

/// What `SyncCrypto` does over libsodium.
void main() {
  test("the signing key is the identity's key", () async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    final loaded = await testCrypto(identity);
    addTearDown(loaded.dispose);

    expect(loaded.publicKey, identity.publicKey);
    final message = Uint8List.fromList(utf8.encode("hello"));
    expect(
      loaded.verify(message, loaded.sign(message), identity.publicKey),
      isTrue,
    );
    expect(
      loaded.verify(
        Uint8List.fromList(utf8.encode("other")),
        loaded.sign(message),
        identity.publicKey,
      ),
      isFalse,
    );
    expect(loaded.verify(message, [1, 2, 3], identity.publicKey), isFalse);
    expect(loaded.verify(message, loaded.sign(message), [1, 2, 3]), isFalse);
  });

  test("the exchange key is its own key, not the seed's twin", () async {
    final sodium = await testSodium();
    final identity = await SyncIdentity.load(FakeSecretStore());
    final loaded = await testCrypto(identity);
    addTearDown(loaded.dispose);

    // The key the identity seed would give if it were handed to crypto_box
    // directly: the curve25519 twin of the signing key.
    final seed = SecureKey.fromList(
      sodium,
      Uint8List.fromList(await identity.keyPair.extractPrivateKeyBytes()),
    );
    addTearDown(seed.dispose);
    final twin = sodium.crypto.box.seedKeyPair(seed);
    addTearDown(twin.secretKey.dispose);

    expect(loaded.exchangePublicKey, isNot(twin.publicKey));
    expect(loaded.exchangePublicKey.length, 32);
  });

  test("two devices derive the same shared key, from either side", () async {
    final a = await testCrypto(await SyncIdentity.load(FakeSecretStore()));
    final b = await testCrypto(await SyncIdentity.load(FakeSecretStore()));
    addTearDown(a.dispose);
    addTearDown(b.dispose);

    final aIsLower =
        SyncIdentity.idOf(
          a.publicKey,
        ).compareTo(SyncIdentity.idOf(b.publicKey)) <
        0;
    final fromA = a.sharedKeyWith(b.exchangePublicKey, weAreLowerId: aIsLower);
    final fromB = b.sharedKeyWith(a.exchangePublicKey, weAreLowerId: !aIsLower);

    expect(fromA, fromB);
    expect(fromA.length, 32);
    expect(
      () => a.sharedKeyWith(Uint8List(5), weAreLowerId: true),
      throwsArgumentError,
    );
  });

  test("a disposed SyncCrypto refuses to work", () async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    final loaded = await testCrypto(identity);
    loaded.dispose();
    loaded.dispose();

    expect(() => loaded.sign([1]), throwsA(isA<StateError>()));
    expect(
      () => loaded.verify([1], List.filled(64, 0), identity.publicKey),
      throwsA(isA<StateError>()),
    );
  });

  test("a secretstream push is pulled whole and in order", () async {
    final sodium = await testSodium();
    final key = sodium.crypto.secretStream.keygen();
    addTearDown(key.dispose);

    final pushed = StreamController<SecretStreamPlainMessage>();
    final wire = StreamController<SecretStreamCipherMessage>();
    final stream = sodium.crypto.secretStream.pushEx(
      messageStream: pushed.stream,
      key: key,
    );
    final pulled = sodium.crypto.secretStream.pullEx(
      cipherStream: wire.stream,
      key: key,
    );

    final cipherFrames = <int>[];
    final got = <String>[];
    final done = Completer<void>();
    stream.listen((cipher) {
      cipherFrames.add(cipher.message.length);
      wire.add(cipher);
    }, onDone: () => unawaited(wire.close()));
    pulled.listen(
      (plain) => got.add(utf8.decode(plain.message)),
      onDone: done.complete,
    );

    pushed
      ..add(SecretStreamPlainMessage(Uint8List.fromList(utf8.encode("one"))))
      ..add(SecretStreamPlainMessage(Uint8List.fromList(utf8.encode("two"))));
    unawaited(pushed.close());
    await done.future;

    // Closing the push stream sends a final empty message the pull delivers
    // before its stream ends.
    expect(got, ["one", "two", ""]);
    expect(
      cipherFrames.first,
      sodium.crypto.secretStream.headerBytes,
      reason: "the header is the first message of a direction",
    );
  });
}
