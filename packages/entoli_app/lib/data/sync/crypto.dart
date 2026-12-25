import "dart:typed_data";

import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";

/// This device's sync cryptography, from libsodium.
///
/// [signing] is seeded from the same stored identity seed as [identity], so
/// its public key is the one device ids and fingerprints already name.
final class SyncCrypto {
  SyncCrypto._(this.sodium, this._signing, this._exchange);

  /// Builds the signing key from [identity]'s seed, and with it the device's
  /// X25519 exchange key — libsodium's own derivation from the same seed, so
  /// the device still has one secret to hold.
  static Future<SyncCrypto> load(Sodium sodium, SyncIdentity identity) async {
    final seed = SecureKey.fromList(
      sodium,
      Uint8List.fromList(await identity.keyPair.extractPrivateKeyBytes()),
    );
    try {
      final signing = sodium.crypto.sign.seedKeyPair(seed);
      if (!sodium.memcmp(signing.publicKey, identity.publicKey)) {
        throw StateError("identity seed does not derive its public key");
      }
      return SyncCrypto._(sodium, signing, sodium.crypto.box.seedKeyPair(seed));
    } finally {
      seed.dispose();
    }
  }

  final Sodium sodium;
  final KeyPair _signing;
  final KeyPair _exchange;

  /// This device's Ed25519 public key, as [SyncIdentity.publicKey] holds it.
  Uint8List get publicKey => _signing.publicKey;

  /// This device's X25519 public key, which a device card carries.
  Uint8List get exchangePublicKey => _exchange.publicKey;

  SecureKey get _exchangeSecretKey => _exchange.secretKey;

  /// libsodium's deterministic Ed25519 signature over [message].
  Uint8List sign(List<int> message) => sodium.crypto.sign.detached(
    message: Uint8List.fromList(message),
    secretKey: _signing.secretKey,
  );

  bool verify(List<int> message, List<int> signature, List<int> publicKey) =>
      sodium.crypto.sign.verifyDetached(
        message: Uint8List.fromList(message),
        signature: Uint8List.fromList(signature),
        publicKey: Uint8List.fromList(publicKey),
      );

  /// The shared key this device and [remoteExchangeKey] hold: libsodium's
  /// `crypto_kx`, with the lower device id as the client so both sides name
  /// the same direction's key. The key both devices take is the client's
  /// sending one, the server's receiving one.
  Uint8List sharedKeyWith(
    List<int> remoteExchangeKey, {
    required bool weAreLowerId,
  }) {
    final kx = weAreLowerId
        ? sodium.crypto.kx.clientSessionKeys(
            clientPublicKey: _exchange.publicKey,
            clientSecretKey: _exchangeSecretKey,
            serverPublicKey: Uint8List.fromList(remoteExchangeKey),
          )
        : sodium.crypto.kx.serverSessionKeys(
            serverPublicKey: _exchange.publicKey,
            serverSecretKey: _exchangeSecretKey,
            clientPublicKey: Uint8List.fromList(remoteExchangeKey),
          );
    try {
      return (weAreLowerId ? kx.tx : kx.rx).extractBytes();
    } finally {
      kx.rx.dispose();
      kx.tx.dispose();
    }
  }

  void dispose() {
    _signing.secretKey.dispose();
    _exchange.secretKey.dispose();
  }
}
