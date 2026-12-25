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
  static const _signed = "entoli-cloud-card-v1";

  /// The device as pairing with it files it.
  final PairedDevice device;

  /// Whether reaching the device may mean waking it, as a phone's does.
  final bool sleeps;

  final DateTime _postedOn;

  /// Whether the device, or the install of Entoli on it, is gone.
  bool get isStale => DateTime.now().difference(_postedOn) > _life;

  static const _life = Duration(days: 30);

  final List<int> _exchangeKey;

  static String noteOf(String deviceId) => "$_prefix$deviceId";

  /// The text of [crypto]'s card, the same for the whole of [day].
  static Future<String> write(
    SyncCrypto crypto, {
    required String name,
    required bool sleeps,
    required DateTime day,
  }) async {
    final exchangeKey = crypto.exchangePublicKey;
    final signature = crypto.sign(_toSign(exchangeKey));
    return jsonEncode({
      "publicKey": base64Encode(crypto.publicKey),
      "exchangeKey": base64Encode(exchangeKey),
      "signature": base64Encode(signature),
      "name": name,
      "sleeps": sleeps,
      "day": DateTime.utc(day.year, day.month, day.day).toIso8601String(),
    });
  }

  /// The cards among [notes], by the id of the device whose each is.
  static Future<Map<String, DeviceCard>> allIn(
    Map<String, String> notes,
    SyncCrypto crypto,
  ) async {
    final cards = <String, DeviceCard>{};
    for (final MapEntry(key: note, value: text) in notes.entries) {
      final card = await read(note, text, crypto);
      if (card != null) cards[card.device.id] = card;
    }
    return cards;
  }

  /// The card in a note, or null where the note is not one or does not prove
  /// itself the device's it names.
  static Future<DeviceCard?> read(
    String note,
    String text,
    SyncCrypto crypto,
  ) async {
    if (!note.startsWith(_prefix)) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      final publicKey = base64Decode(json["publicKey"] as String);
      final exchangeKey = base64Decode(json["exchangeKey"] as String);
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

  Future<String> pairingSecret(SyncCrypto crypto) async {
    final secret = crypto.sharedKeyWith(
      Uint8List.fromList(_exchangeKey),
      weAreLowerId:
          SyncIdentity.idOf(crypto.publicKey).compareTo(device.id) < 0,
    );
    return encodeLinkBytes(secret);
  }

  static List<int> _toSign(List<int> exchangeKey) => [
    ...utf8.encode(_signed),
    ...exchangeKey,
  ];
}
