import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/link_bytes.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";

import "../crypto.dart";

/// What a device leaves on the cloud board for the user's others to pair with
/// it by: its public keys and its name, signed. Two devices that read each
/// other's cards each work out the same pairing secret from their own private
/// key and the other's public one, so the board never holds it.
class DeviceCard {
  DeviceCard._({
    required this.device,
    required this.sleeps,
    required this._postedOn,
    required this._exchangeKey,
  });

  static const _prefix = "device/";

  /// Carries the version of what the card means: the signature context was
  /// bumped with protocol 16 so a card from before the libsodium exchange key
  /// is refused rather than paired into a secret neither side can derive.
  static const _signed = "entoli-cloud-card-v2";
  static final _signedBytes = utf8.encode(_signed);

  /// The device as pairing with it files it.
  final PairedDevice device;

  /// Whether reaching the device may mean waking it, as a phone's does.
  final bool sleeps;

  final DateTime _postedOn;

  /// Whether the device, or the install of Entoli on it, is gone.
  bool get isStale => DateTime.now().difference(_postedOn) > _life;

  static const _life = Duration(days: 30);

  final Uint8List _exchangeKey;

  static String noteOf(String deviceId) => "$_prefix$deviceId";

  /// The text of [crypto]'s card, the same for the whole of [day].
  static String write(
    SyncCrypto crypto, {
    required String name,
    required bool sleeps,
    required DateTime day,
  }) {
    final exchangeKey = crypto.exchangePublicKey;
    final signature = crypto.sign(_toSign(exchangeKey));
    return jsonEncode({
      "publicKey": crypto.publicKeyB64,
      "exchangeKey": base64Encode(exchangeKey),
      "signature": base64Encode(signature),
      "name": name,
      "sleeps": sleeps,
      "day": DateTime.utc(day.year, day.month, day.day).toIso8601String(),
    });
  }

  /// The cards among [notes], by the id of the device whose each is.
  static Map<String, DeviceCard> allIn(
    Map<String, String> notes,
    SyncCrypto crypto,
  ) {
    final cards = <String, DeviceCard>{};
    for (final MapEntry(key: note, value: text) in notes.entries) {
      final card = read(note, text, crypto);
      if (card != null) cards[card.device.id] = card;
    }
    return cards;
  }

  /// The card in a note, or null where the note is not one or does not prove
  /// itself the device's it names.
  static DeviceCard? read(String note, String text, SyncCrypto crypto) {
    if (!note.startsWith(_prefix)) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      final publicKey = base64Decode(json["publicKey"] as String);
      final exchangeKey = base64Decode(json["exchangeKey"] as String);
      if (exchangeKey.length != crypto.sodium.crypto.kx.publicKeyBytes) {
        return null;
      }
      final id = SyncIdentity.idOf(publicKey);
      final isTheirs = crypto.verify(
        _toSign(exchangeKey),
        base64Decode(json["signature"] as String),
        publicKey,
      );
      if (!isTheirs || note != noteOf(id)) return null;
      return DeviceCard._(
        device: PairedDevice(
          id: id,
          name: json["name"] as String,
          publicKey: base64Encode(publicKey),
          addedAt: DateTime.now(),
          viaCloud: true,
        ),
        sleeps: json["sleeps"] as bool,
        postedOn: DateTime.parse(json["day"] as String),
        exchangeKey: exchangeKey,
      );
    } catch (_) {
      return null;
    }
  }

  String pairingSecret(SyncCrypto crypto) {
    final secret = crypto.sharedKeyWith(
      _exchangeKey,
      weAreLowerId: crypto.id.compareTo(device.id) < 0,
    );
    return encodeLinkBytes(secret);
  }

  static Uint8List _toSign(List<int> exchangeKey) =>
      Uint8List.fromList([..._signedBytes, ...exchangeKey]);
}
