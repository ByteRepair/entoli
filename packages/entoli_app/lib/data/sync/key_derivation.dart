import "dart:convert";

import "package:cryptography/cryptography.dart";
import "package:cryptography/dart.dart";

/// HKDF-SHA256 of [secret], under the label [info].
///
/// `Hmac` on Android is `javax.crypto`, which refuses the empty-salt key
/// HKDF's extract step builds ("Empty key"); `DartHmac` keeps it in Dart.
Future<SecretKey> deriveKey(List<int> secret, String info, {int length = 32}) =>
    Hkdf(
      hmac: DartHmac.sha256(),
      outputLength: length,
    ).deriveKey(secretKey: SecretKey(secret), info: utf8.encode(info));
