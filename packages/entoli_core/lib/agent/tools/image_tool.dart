import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show formatSize;
import "../../model/l10n/translation.dart";
import "../../model/mime.dart" show sniffMime;
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart" show unreachable;
import "turn.dart";

const imageGenerationToolName = "image_generation";

/// Generate an image and show it in the reply. Offered only where Settings >
/// Image Generation names a model. Not gated: its references reach only what
/// `read` sends the chat model unasked, the label names them, and the setting
/// is the user's consent to the image provider.
class ImageGenerationTool extends AgentTool {
  ImageGenerationTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.images;

  @override
  String get name => imageGenerationToolName;

  @override
  bool get offered => offer.images;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.generatingAnImage);

  @override
  String get description =>
      "Generate an image from a text description. The "
      "image is shown to the user in the chat and attached to the result. "
      "Describe the subject, style and composition in full: the image model "
      "has no other context. Give `references` to edit an image or draw "
      "after one.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "prompt": {
        "type": "string",
        "description": "What the image should show.",
      },
      "references": {
        "type": "array",
        "items": {"type": "string"},
        "description":
            "Optional PNG, JPEG or WebP images to edit or take after, as "
            "paths the way `read` takes them. Not every image model accepts "
            "them.",
      },
    },
    "required": ["prompt"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final prompt = stringArg(call.argumentsJson, "prompt");
    final paths = _pathsIn(decodeArgs(call.argumentsJson)?["references"]);
    if (prompt == null || paths == null) {
      yield* toolRejected(
        call,
        'The $imageGenerationToolName tool takes {"prompt": "...", '
        '"references": ["path", ...]}, references optional.',
      );
      return;
    }
    if (paths.length > _maxReferences) {
      yield* toolRejected(
        call,
        "The $imageGenerationToolName tool takes at most $_maxReferences "
        "references.",
      );
      return;
    }
    // The paths are named because their bytes leave the device.
    yield toolCalled(
      call,
      paths.isEmpty ? prompt : "$prompt (from ${paths.join(", ")})",
    );
    final List<ImageEvent> saved;
    try {
      final references = <LlmAttachment>[];
      var left = _maxReferenceBytes;
      for (final path in paths) {
        final image = await _reference(path, turn, left);
        left -= image.bytes.length;
        references.add(image);
      }
      final images = await turn.generateImage!(prompt, references: references);
      saved = [for (final image in images) await turn.saved(image)];
    } catch (e) {
      yield toolFailed(call, "$e");
      return;
    }
    if (saved.isEmpty) {
      yield toolFailed(call, "The image model returned no image.");
      return;
    }
    yield* Stream.fromIterable(saved);
    yield toolOk(
      call,
      "Generated ${saved.length} image(s), attached below and "
      "shown to the user in the chat.",
    );
  }

  /// The paths a `references` argument names: none where it is left out, null
  /// where it is not a list of paths.
  static List<String>? _pathsIn(Object? value) => switch (value) {
    null => const [],
    List() when value.every((e) => e is String && e.isNotEmpty) =>
      value.cast<String>(),
    _ => null,
  };

  /// The image at [shown], read where the agent may read without asking, and
  /// no larger than the [left] of the references' budget.
  Future<LlmAttachment> _reference(String shown, Turn turn, int left) async {
    final path = turn.resolvePath(shown);
    if (await unreachable(turn, path) case final problem?) {
      throw _Unusable(problem);
    }
    if (turn.fs.isDirectorySync(path)) {
      throw _Unusable("$shown is a folder, not an image.");
    }
    final file = turn.fs.file(path);
    if (!file.existsSync()) throw _Unusable("File not found: $shown");
    // Before the read, so a huge file is never loaded to be refused.
    void fits(int size) {
      if (size <= left) return;
      throw _Unusable(
        "$shown is ${formatSize(size)}; the references may come to "
        "${formatSize(_maxReferenceBytes)} together. Downscale them.",
      );
    }

    fits(await file.length());
    final bytes = await file.readAsBytes();
    // Again, for a file that grew between the two.
    fits(bytes.length);
    final type = sniffMime(bytes);
    if (!_referenceTypes.contains(type)) {
      throw _Unusable("$shown is not a PNG, JPEG or WebP image.");
    }
    return LlmAttachment(
      filename: p.basename(path),
      mimeType: type!,
      bytes: bytes,
    );
  }
}

/// What gpt-image's edits and Gemini both take.
const _referenceTypes = {"image/png", "image/jpeg", "image/webp"};

/// For all of a call's references: Gemini documents 20 MB of inline data a
/// request, base64 adds a third, and the prompt and JSON need room too.
const _maxReferenceBytes = 14 * 1000 * 1000;

/// What gpt-image's edits take.
const _maxReferences = 16;

class _Unusable implements Exception {
  const _Unusable(this.message);

  final String message;

  @override
  String toString() => message;
}
