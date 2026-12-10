import "dart:convert";

import "package:cryptography/cryptography.dart";
import "package:cryptography/dart.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";

/// What a device leaves on the cloud board for the user's others to pair with
/// it by: its public keys and its name, signed.
///
/// Two devices that read each other's cards each work out the same pairing
/// secret from their own private key and the other's public one, so the board
/// never holds it.
class DeviceCard {
  DeviceCard._({
    required this.device,
    required this.sleeps,
    required this.postedOn,
    required this._exchangeKey,
  });

  static const _prefix = "device/";
  static const _signed = "entoli-cloud-card-v1";
  static const _exchangeInfo = "entoli-cloud-exchange-v1";
  static const _secretInfo = "entoli-cloud-pair-v1";

  /// The device as pairing with it files it.
  final PairedDevice device;

  /// Whether reaching the device may mean waking it, as a phone's does.
  final bool sleeps;

  /// The day the device last put its card up.
  final DateTime postedOn;

  final List<int> _exchangeKey;

  static String noteOf(String deviceId) => "$_prefix$deviceId";

  /// The text of [identity]'s card, the same for the whole of [day].
  static Future<String> write(
    SyncIdentity identity, {
    required String name,
    required bool sleeps,
    required DateTime day,
  }) async {
    final keys = await _exchangeKeys(identity);
    final exchangeKey = (await keys.extractPublicKey()).bytes;
    // The Dart one, whose signature is the same every time. The platform's
    // is not, and devices would go on posting new cards at each other.
    final signature = await DartEd25519().sign(
      _toSign(exchangeKey),
      keyPair: identity.keyPair,
    );
    return jsonEncode({
      "publicKey": identity.publicKeyB64,
      "exchangeKey": base64Encode(exchangeKey),
      "signature": base64Encode(signature.bytes),
      "name": name,
      "sleeps": sleeps,
      "day": DateTime.utc(day.year, day.month, day.day).toIso8601String(),
    });
  }

  /// The card in a note, or null where the note is not one or does not prove
  /// itself the device's it names.
  static Future<DeviceCard?> read(String note, String text) async {
    if (!note.startsWith(_prefix)) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      final publicKey = base64Decode(json["publicKey"] as String);
      final exchangeKey = base64Decode(json["exchangeKey"] as String);
      final id = SyncIdentity.idOf(publicKey);
      final isTheirs = await Ed25519().verify(
        _toSign(exchangeKey),
        signature: Signature(
          base64Decode(json["signature"] as String),
          publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
        ),
      );
      if (!isTheirs || note != noteOf(id)) return null;
      final day = DateTime.parse(json["day"] as String);
      return DeviceCard._(
        device: PairedDevice(
          id: id,
          name: json["name"] as String,
          publicKey: base64Encode(publicKey),
          addedAt: DateTime.now(),
        ),
        sleeps: json["sleeps"] as bool,
        postedOn: day,
        exchangeKey: exchangeKey,
      );
    } catch (_) {
      return null;
    }
  }

  /// The secret [identity] and this card's device share.
  Future<String> pairingSecret(SyncIdentity identity) async {
    final shared = await X25519().sharedSecretKey(
      keyPair: await _exchangeKeys(identity),
      remotePublicKey: SimplePublicKey(_exchangeKey, type: KeyPairType.x25519),
    );
    final ids = [identity.id, device.id]..sort();
    final secret = await _derive(
      await shared.extractBytes(),
      "$_secretInfo/${ids.join("/")}",
    );
    return base64UrlEncode(secret).replaceAll("=", "");
  }

  /// Derived from the identity rather than kept beside it, so the device
  /// has one key to hold.
  static Future<SimpleKeyPair> _exchangeKeys(SyncIdentity identity) async =>
      X25519().newKeyPairFromSeed(
        await _derive(
          await identity.keyPair.extractPrivateKeyBytes(),
          _exchangeInfo,
        ),
      );

  // `DartHmac`, as a derivation with no salt has to name one; see "The
  // handshake" in AGENTS.md.
  static Future<List<int>> _derive(List<int> from, String info) async =>
      (await Hkdf(hmac: DartHmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(from),
        info: utf8.encode(info),
      )).extractBytes();

  static List<int> _toSign(List<int> exchangeKey) => [
    ...utf8.encode(_signed),
    ...exchangeKey,
  ];
}
