import "dart:convert";
import "dart:typed_data";

/// The longest link Entoli makes, the same everywhere; Windows sets it, a
/// command line there being 32,767 characters with the quoted exe path included.
const appLinkMaxLength = 32000;

/// [bytes] as a link carries them: base64url, unpadded.
String encodeLinkBytes(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll("=", "");

int encodedLinkLength(int bytes) => (bytes * 4 + 2) ~/ 3;

/// The inverse of [encodeLinkBytes], padded or not. Throws a
/// [FormatException] where [text] is not base64url.
Uint8List decodeLinkBytes(String text) =>
    base64Url.decode(base64Url.normalize(text.trim()));
