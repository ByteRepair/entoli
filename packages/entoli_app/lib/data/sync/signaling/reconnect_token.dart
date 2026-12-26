import "dart:convert";

import "package:crypto/crypto.dart";

/// What a paired device proves a reconnect with: derived from the pair's
/// secret under its own label, so it is not the relay room's name
/// (`RelaySignaler.roomFor`) — a LAN observer who captures a probe or an offer
/// cannot find the room the pair meets in.
class ReconnectToken {
  const ReconnectToken._();

  /// Twelve bytes of the hash, base64url, unpadded and lowercased: what the
  /// LAN routes are armed with and what a probe and an offer prove.
  static String of(String psk) {
    final digest = sha256
        .convert(utf8.encode("entoli-reconnect-v1:$psk"))
        .bytes;
    return base64Url
        .encode(digest.sublist(0, 12))
        .replaceAll("=", "")
        .toLowerCase();
  }
}
