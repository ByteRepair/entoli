import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:cryptography/cryptography.dart"
    show Ed25519, KeyPairType, Signature, SimplePublicKey;
import "package:entoli_app/data/sync/crypto.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sodium/sodium.dart";

import "../../fakes.dart";

/// That libsodium is loaded and does what sync asks of it.
void main() {
  late Sodium sodium;

  setUpAll(() async {
    sodium = await SodiumInit.init();
  });

  test("the signing key is the identity's key", () async {
    final identity = await SyncIdentity.load(FakeSecretStore());
    final crypto = SyncCrypto.load(sodium, identity);
    final loaded = await crypto;
    addTearDown(loaded.dispose);

    expect(loaded.publicKey, identity.publicKey);
    final message = utf8.encode("hello");
    final verified = await Ed25519().verify(
      message,
      signature: Signature(
        loaded.sign(message),
        publicKey: SimplePublicKey(
          identity.publicKey,
          type: KeyPairType.ed25519,
        ),
      ),
    );
    expect(verified, isTrue);
  });

  test("two kx keypairs derive the same session keys on both sides", () {
    final client = sodium.crypto.kx.keyPair();
    final server = sodium.crypto.kx.keyPair();
    addTearDown(client.secretKey.dispose);
    addTearDown(server.secretKey.dispose);

    final c = sodium.crypto.kx.clientSessionKeys(
      clientPublicKey: client.publicKey,
      clientSecretKey: client.secretKey,
      serverPublicKey: server.publicKey,
    );
    final s = sodium.crypto.kx.serverSessionKeys(
      serverPublicKey: server.publicKey,
      serverSecretKey: server.secretKey,
      clientPublicKey: client.publicKey,
    );
    addTearDown(c.rx.dispose);
    addTearDown(c.tx.dispose);
    addTearDown(s.rx.dispose);
    addTearDown(s.tx.dispose);

    expect(c.tx.extractBytes(), s.rx.extractBytes());
    expect(c.rx.extractBytes(), s.tx.extractBytes());
    expect(c.tx.extractBytes(), isNot(c.rx.extractBytes()));
  });

  test("a secretstream push is pulled whole and in order", () async {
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
