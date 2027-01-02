import "dart:typed_data";

import "../mime.dart";

/// The images a card's `<img>` draws.
const cardImageTypes = {"image/png", "image/gif", "image/jpeg", "image/webp"};

/// The MIME type of [bytes] where it is one of [cardImageTypes]; null
/// otherwise. Read from the signature, since a name's extension says nothing
/// of what a file holds.
String? cardImageType(Uint8List bytes) {
  final type = sniffMime(bytes);
  return cardImageTypes.contains(type) ? type : null;
}
