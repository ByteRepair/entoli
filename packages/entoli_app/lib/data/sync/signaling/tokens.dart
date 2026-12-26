import "dart:convert";

import "package:crypto/crypto.dart";

/// Twelve bytes of the SHA-256 of [material], base64url and lowercase — the
/// opaque name a derived thing is given. Twelve bytes are sixteen characters
/// with no padding.
String tokenOf(String material) => base64Url
    .encode(sha256.convert(utf8.encode(material)).bytes.sublist(0, 12))
    .toLowerCase();

/// What a paired device proves a reconnect with: derived from the pair's
/// secret under its own label, so it is not the relay room's name
/// (`RelaySignaler.roomFor`) — a LAN observer who captures a probe or an offer
/// cannot find the room the pair meets in.
class ReconnectToken {
  const ReconnectToken._();

  static String of(String psk) => tokenOf("entoli-reconnect-v1:$psk");
}
