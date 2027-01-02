import "dart:typed_data";

import "package:mime/mime.dart";

import "models.dart";

/// What a viewer is told a workspace file is: an `ACTION_VIEW` intent's type, a
/// `Blob`'s. `application/octet-stream` throws away the one fact that decides
/// whether anything opens it at all, so an unrecognised file is offered as text,
/// which is what most of a workspace is. Here there is only the name, where
/// [attachmentMime] can sniff the bytes.
String viewerMime(String path) {
  final looked = lookupMimeType(path);
  if (looked != null && looked != "application/octet-stream") return looked;
  return "text/plain";
}

/// What an attachment is: nothing names a type for most source files, and
/// whether the bytes read as text is settled by a NUL in the first few KB
/// rather than by the name.
String attachmentMime(String name, Uint8List bytes, {String? declared}) {
  final type = declared ?? sniffMime(bytes, name: name);
  if (type != null && type != "application/octet-stream") return type;
  return bytes.take(4096).contains(0)
      ? "application/octet-stream"
      : "text/plain";
}

/// A pasted file as an attachment: a paste without a name is named for what its
/// bytes are.
Attachment pastedAttachment(Uint8List bytes, {String? name, String? declared}) {
  final type = attachmentMime(name ?? "", bytes, declared: declared);
  return Attachment(
    filename: name ?? "pasted.${extensionFromMime(type) ?? "bin"}",
    mimeType: type,
    bytes: bytes,
  );
}

/// The raster images the app draws and hands to a model as themselves.
const rasterImageTypes = {"image/png", "image/gif", "image/jpeg", "image/webp"};

/// What [bytes] are by their magic number, then by [name]'s extension; null
/// where neither says.
String? sniffMime(Uint8List bytes, {String name = ""}) => lookupMimeType(
  name,
  headerBytes: bytes.length > defaultMagicNumbersMaxLength
      ? Uint8List.sublistView(bytes, 0, defaultMagicNumbersMaxLength)
      : bytes,
);
