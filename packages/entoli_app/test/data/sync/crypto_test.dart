import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/identity.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sodium/sodium.dart";

import "../../fakes.dart";

/// The two keys `SyncCrypto` holds and the refusals it makes.
void main() {
  test("the signing key is the identity's, and verify never throws", () async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    final crypto = await testCrypto(identity);

    expect(crypto.publicKey, identity.publicKey);
    expect(crypto.id, identity.id);
    final message = Uint8List.fromList(utf8.encode("hello"));
    expect(
      crypto.verify(message, crypto.sign(message), identity.publicKey),
      isTrue,
    );
    // A wrong length is a signature that is simply not one.
    expect(crypto.verify(message, Uint8List(5), identity.publicKey), isFalse);
    expect(crypto.verify(message, crypto.sign(message), Uint8List(5)), isFalse);
  });

  test("the exchange key is its own key, not the seed's twin", () async {
    final sodium = await testSodium;
    final identity = await SyncIdentity.load(FakeSecretStore());
    final crypto = await testCrypto(identity);

    // What the identity seed would give handed to crypto_box directly: the
    // curve25519 twin of the signing key, which would make the key published
    // in a device card the one that signs.
    final seed = SecureKey.fromList(
      sodium,
      Uint8List.fromList(await identity.keyPair.extractPrivateKeyBytes()),
    );
    addTearDown(seed.dispose);
    final twin = sodium.crypto.box.seedKeyPair(seed);
    addTearDown(twin.secretKey.dispose);

    expect(crypto.exchangePublicKey, isNot(twin.publicKey));
  });

  test("a disposed SyncCrypto refuses to work", () async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    final crypto = await testCrypto(identity);
    crypto.dispose();

    expect(() => crypto.sign(Uint8List(1)), throwsA(isA<StateError>()));
    expect(
      () => crypto.verify(Uint8List(1), Uint8List(64), identity.publicKey),
      throwsA(isA<StateError>()),
    );
  });
}
