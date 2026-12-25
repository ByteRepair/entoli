import "dart:typed_data";

import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";

/// This device's sync cryptography, from libsodium.
///
/// [signing] is seeded from the same stored identity seed as [identity], so
/// its public key is the one device ids and fingerprints already name.
final class SyncCrypto {
  SyncCrypto._(this.sodium, this._signing);

  /// Builds the signing key from [identity]'s seed.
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
      return SyncCrypto._(sodium, signing);
    } finally {
      seed.dispose();
    }
  }

  final Sodium sodium;
  final KeyPair _signing;

  /// This device's Ed25519 public key, as [SyncIdentity.publicKey] holds it.
  Uint8List get publicKey => _signing.publicKey;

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

  void dispose() => _signing.secretKey.dispose();
}
