import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show formatSize;
import "../../model/l10n/translation.dart";
import "../../model/mime.dart" show sniffMime;
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart" show stringListArg, unreachable;
import "turn.dart";

const imageGenerationToolName = "image_generation";

/// Generate an image and show it in the reply. Offered only where Settings >
/// Image Generation names a model. Not gated: it touches neither the workspace
/// nor the shell, and the setting is the user's consent.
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
    final args = decodeArgs(call.argumentsJson);
    final prompt = stringArg(call.argumentsJson, "prompt");
    if (prompt == null) {
      yield* toolRejected(
        call,
        'The $imageGenerationToolName tool takes {"prompt": "..."}.',
      );
      return;
    }
    yield toolCalled(call, prompt);
    final List<ImageEvent> saved;
    try {
      final references = [
        for (final path in stringListArg(args?["references"]) ?? const [])
          await _reference(path, turn),
      ];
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

  /// The image at [shown], read where the agent may read without asking.
  Future<LlmAttachment> _reference(String shown, Turn turn) async {
    final path = turn.resolvePath(shown);
    if (await unreachable(turn, path) case final problem?) {
      throw _Unusable(problem);
    }
    final file = turn.fs.file(path);
    if (!file.existsSync()) throw _Unusable("File not found: $shown");
    final bytes = await file.readAsBytes();
    final type = sniffMime(bytes);
    if (!_referenceTypes.contains(type)) {
      throw _Unusable("$shown is not a PNG, JPEG or WebP image.");
    }
    if (bytes.length > _maxReferenceBytes) {
      throw _Unusable(
        "$shown is ${formatSize(bytes.length)}, over the "
        "${formatSize(_maxReferenceBytes)} a reference may be. Downscale it.",
      );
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

/// Gemini takes 20 MB of inline data in a request, and base64 adds a third.
const _maxReferenceBytes = 15 * 1000 * 1000;

class _Unusable implements Exception {
  const _Unusable(this.message);

  final String message;

  @override
  String toString() => message;
}
