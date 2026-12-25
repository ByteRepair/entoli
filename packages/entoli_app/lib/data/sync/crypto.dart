import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";

/// This device's sync cryptography, from libsodium.
///
/// The signing key is the identity's stored seed; the X25519 exchange key is
/// a BLAKE2b of that seed under a label of its own, so the device has one
/// secret to hold and the key it publishes in device cards is not the
/// curve25519 twin of the one that signs.
final class SyncCrypto {
  SyncCrypto._(this.sodium, this._signing, this._exchange);

  static const _exchangeInfo = "entoli-cloud-exchange-v1";

  /// Builds the keys from [identity]'s seed.
  static Future<SyncCrypto> load(Sodium sodium, SyncIdentity identity) async {
    final seed = SecureKey.fromList(
      sodium,
      Uint8List.fromList(await identity.keyPair.extractPrivateKeyBytes()),
    );
    KeyPair? signing;
    try {
      signing = sodium.crypto.sign.seedKeyPair(seed);
      if (!sodium.memcmp(signing.publicKey, identity.publicKey)) {
        throw StateError("identity seed does not derive its public key");
      }
      final exchangeSeed = SecureKey.fromList(
        sodium,
        sodium.crypto.genericHash.call(
          message: Uint8List.fromList(utf8.encode(_exchangeInfo)),
          outLen: 32,
          key: seed,
        ),
      );
      try {
        return SyncCrypto._(
          sodium,
          signing,
          sodium.crypto.box.seedKeyPair(exchangeSeed),
        );
      } finally {
        exchangeSeed.dispose();
      }
    } catch (_) {
      signing?.secretKey.dispose();
      rethrow;
    } finally {
      seed.dispose();
    }
  }

  /// The two sending keys a `crypto_kx` exchange between [mine] and [theirs]
  /// produces, named for the role that sends under each and the same pair
  /// from either end: the server's sending key is the client's receiving one.
  static ({SecureKey clientSend, SecureKey serverSend}) sessionKeys(
    Sodium sodium, {
    required KeyPair mine,
    required Uint8List theirs,
    required bool weAreClient,
  }) {
    final kx = weAreClient
        ? sodium.crypto.kx.clientSessionKeys(
            clientPublicKey: mine.publicKey,
            clientSecretKey: mine.secretKey,
            serverPublicKey: theirs,
          )
        : sodium.crypto.kx.serverSessionKeys(
            serverPublicKey: mine.publicKey,
            serverSecretKey: mine.secretKey,
            clientPublicKey: theirs,
          );
    try {
      return (
        clientSend: SecureKey.fromList(
          sodium,
          (weAreClient ? kx.tx : kx.rx).extractBytes(),
        ),
        serverSend: SecureKey.fromList(
          sodium,
          (weAreClient ? kx.rx : kx.tx).extractBytes(),
        ),
      );
    } finally {
      kx.dispose();
    }
  }

  final Sodium sodium;
  final KeyPair _signing;
  final KeyPair _exchange;
  bool _disposed = false;

  /// This device's Ed25519 public key, as [SyncIdentity.publicKey] holds it.
  Uint8List get publicKey => _signing.publicKey;

  String get publicKeyB64 => base64Encode(_signing.publicKey);

  /// The id this key stands for, as [SyncIdentity.idOf] derives it.
  String get id => SyncIdentity.idOf(_signing.publicKey);

  /// This device's X25519 public key, which a device card carries.
  Uint8List get exchangePublicKey => _exchange.publicKey;

  /// libsodium's deterministic Ed25519 signature over [message].
  Uint8List sign(Uint8List message) {
    _check();
    return sodium.crypto.sign.detached(
      message: message,
      secretKey: _signing.secretKey,
    );
  }

  /// Whether [publicKey] made [signature] over [message]. A wrong-length
  /// signature or key is simply not a valid one, never an exception.
  bool verify(Uint8List message, Uint8List signature, Uint8List publicKey) {
    _check();
    if (signature.length != sodium.crypto.sign.bytes) return false;
    if (publicKey.length != sodium.crypto.sign.publicKeyBytes) return false;
    return sodium.crypto.sign.verifyDetached(
      message: message,
      signature: signature,
      publicKey: publicKey,
    );
  }

  /// The key this device and [remoteExchangeKey] hold: the key both devices
  /// take is the client's sending one, the server's receiving one, with the
  /// lower device id as the client.
  Uint8List sharedKeyWith(
    Uint8List remoteExchangeKey, {
    required bool weAreLowerId,
  }) {
    _check();
    final kx = sessionKeys(
      sodium,
      mine: _exchange,
      theirs: remoteExchangeKey,
      weAreClient: weAreLowerId,
    );
    try {
      return kx.clientSend.extractBytes();
    } finally {
      kx.clientSend.dispose();
      kx.serverSend.dispose();
    }
  }

  void _check() {
    if (_disposed) throw StateError("sync crypto disposed");
  }

  void dispose() {
    _disposed = true;
    _signing.secretKey.dispose();
    _exchange.secretKey.dispose();
  }
}
