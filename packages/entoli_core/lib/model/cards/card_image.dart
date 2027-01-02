import "dart:typed_data";

import "../mime.dart";

/// Why [bytes], the file at [src], cannot be a card's `<img>`; null where it
/// can. Read from the signature, since a name's extension says nothing of
/// what a file holds.
String? cardImageProblem(String src, Uint8List bytes) =>
    rasterImageTypes.contains(sniffMime(bytes))
    ? null
    : "$src is not a PNG, GIF, JPEG or WebP image";
