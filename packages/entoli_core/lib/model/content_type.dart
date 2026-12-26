import "package:mime/mime.dart";

/// Content type for a file path, inferred from its extension, for the artifact
/// HTTP server.
String contentTypeFor(String path) =>
    lookupMimeType(path) ?? "application/octet-stream";
