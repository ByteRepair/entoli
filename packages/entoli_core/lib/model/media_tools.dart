/// The tools a media port answers, named here because the log records the name
/// and the chat draws it.
const pdfToolName = "pdf";
const mediaToolName = "media";
const imageToolName = "image_edit";

/// What a native media call answers: the shim's `result` value, or the message
/// of the failure.
class MediaOutcome {
  const MediaOutcome.ok(this.result) : error = null;

  const MediaOutcome.failed(String this.error) : result = null;

  /// The decoded JSON result: a map, list, string or number.
  final Object? result;
  final String? error;

  bool get ok => error == null;
}

/// The shim operations the `pdf` tool runs. [op] is what the shim dispatches
/// on; [action] is the tool's name for it.
enum PdfOp {
  info("info"),
  extractText("extract_text"),
  render("render"),
  merge("merge");

  const PdfOp(this.action);
  final String action;
  String get op => "pdf.$action";
}

/// The shim operations the `media` tool runs.
enum MediaOp {
  probe("probe"),
  convert("convert"),
  thumbnail("thumbnail");

  const MediaOp(this.action);
  final String action;
  String get op => "media.$action";
}

/// The shim operations the `image_edit` tool runs.
enum ImageOp {
  identify,
  convert,
  resize,
  crop,
  rotate;

  String get action => name;
  String get op => "image.$name";
}

/// The shim operations over the in-process libraries. The tools call it; the
/// adapter binds it to the shim. A missing library leaves the port null on the
/// turn and the tools are not offered.
abstract class MediaPorts {
  /// Runs [op] — a [PdfOp], [MediaOp] or [ImageOp] op — with the shim's request
  /// [args].
  Future<MediaOutcome> call(String op, Map<String, Object?> args);

  /// Stops the call in flight; it ends at its next checkpoint.
  void cancel();

  /// Releases the libraries.
  void close();
}
