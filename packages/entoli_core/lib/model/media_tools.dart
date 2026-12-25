/// The tools a media port answers, named here because the log records the name
/// and the chat draws it.
const pdfToolName = "pdf";
const mediaToolName = "media";
const imageToolName = "image_edit";

/// What a native media call answers: the shim's `result` value, or the message
/// of the failure, or a stop.
class MediaOutcome {
  const MediaOutcome.ok(this.result) : error = null, stopped = false;

  const MediaOutcome.failed(String this.error) : result = null, stopped = false;

  const MediaOutcome.stopped() : result = null, error = null, stopped = true;

  /// The decoded JSON result: a map, list, string or number.
  final Object? result;
  final String? error;
  final bool stopped;

  bool get ok => error == null && !stopped;
}

/// One call running in the media libraries, and the switch that stops it.
abstract interface class MediaCall {
  /// Raises the shim's cancel flag; the work ends at its next checkpoint and
  /// [outcome] answers a stop.
  void cancel();

  Future<MediaOutcome> get outcome;
}

/// The shim operations the `pdf` tool runs. [op] is what the shim dispatches
/// on; [action] is the tool's name for it.
enum PdfOp {
  info("info"),
  extractText("extract_text"),
  render("render"),
  merge("merge"),
  split("split"),
  fillForm("fill_form"),
  create("create");

  const PdfOp(this.action);
  final String action;
  String get op => "pdf.$action";
}

/// The shim operations the `media` tool runs.
enum MediaOp {
  probe("probe"),
  convert("convert"),
  extractAudio("extract_audio"),
  thumbnail("thumbnail"),
  concat("concat");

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
  rotate,
  composite,
  montage,
  strip;

  String get op => "image.$name";
}

/// One set of operations over the in-process libraries. The tools call it; the
/// adapter binds it to the shim. A missing library leaves the port null on the
/// turn and the tools are not offered.
///
/// [op] is one of the [PdfOp], [MediaOp] or [ImageOp] values. [args] is the
/// shim's own request object, passed through as JSON and validated there: the
/// tools check what the model may send, the shim checks what the library needs.
abstract class MediaPorts {
  MediaCall call(String op, Map<String, Object?> args);
}

/// PDFium: read, render, merge, split, fill and create PDFs.
abstract class PdfTools implements MediaPorts {}

/// FFmpeg: probe, convert, extract audio, thumbnails and concatenation.
abstract class MediaTools implements MediaPorts {}

/// ImageMagick: identify and edit images.
abstract class ImageTools implements MediaPorts {}
