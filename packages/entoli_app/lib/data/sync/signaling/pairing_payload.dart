import "dart:convert";
import "dart:math";

import "package:entoli_core/model/link_bytes.dart";
import "dart:typed_data";

/// What one device tells another so the two can find each other and open a
/// data channel; the secret travels only through this object, never through
/// the rendezvous itself. See `handshake.dart`.
class PairingOffer {
  PairingOffer({
    required this.kind,
    required this.psk,
    required this.name,
    this.hosts = const [],
    this.port = 0,
    this.relayUrl = "",
    this.code = "",
  });

  static const lanKind = "lan";
  static const relayKind = "relay";

  final String kind;
  final String psk;
  final String name;

  /// LAN: every address the signaling server answers on, probed at once.
  final List<String> hosts;
  final int port;

  /// Relay mode: the user-supplied WebSocket endpoint; the room is derived
  /// from the secret, not written here.
  final String relayUrl;

  /// The one-time code the LAN server expects while its window is open.
  final String code;

  Map<String, Object> toJson() => {
    "v": 1,
    "kind": kind,
    "psk": psk,
    "name": name,
    if (kind == lanKind) ...{
      "hosts": hosts,
      "port": port,
      if (code.isNotEmpty) "code": code,
    },
    if (kind == relayKind) "relay": relayUrl,
  };

  factory PairingOffer.fromJson(Map<String, dynamic> json) {
    final kind = json["kind"] as String? ?? "";
    return PairingOffer(
      kind: kind,
      psk: json["psk"] as String? ?? "",
      name: json["name"] as String? ?? "",
      hosts: [
        for (final h in (json["hosts"] as List<Object?>? ?? const []))
          h as String,
      ],
      port: json["port"] as int? ?? 0,
      relayUrl: json["relay"] as String? ?? "",
      code: json["code"] as String? ?? "",
    );
  }

  String encode() =>
      "$prefix${encodeLinkBytes(utf8.encode(jsonEncode(toJson())))}";

  static const prefix = "entoli-pair:";

  static PairingOffer? decode(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith(prefix)) return null;
    try {
      return PairingOffer.fromJson(
        jsonDecode(
              utf8.decode(decodeLinkBytes(trimmed.substring(prefix.length))),
            )
            as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }
}

final _random = Random.secure();

/// A fresh pairing secret: 32 random bytes, base64url.
String generatePsk() {
  final bytes = Uint8List(32);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = _random.nextInt(256);
  }
  return encodeLinkBytes(bytes);
}

/// Six characters from an unambiguous set, grouped — typed into the other
/// device when scanning a QR is not convenient.
String generatePairingCode() {
  const alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
  final chars = List.generate(
    6,
    (_) => alphabet[_random.nextInt(alphabet.length)],
  );
  return "${chars.take(3).join()}-${chars.skip(3).join()}";
}
