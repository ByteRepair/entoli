import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart";
import "reach.dart";
import "turn.dart";

/// Identify and edit images with the bundled ImageMagick, in-process and with
/// nothing to install.
class ImageEditTool extends MediaToolBase {
  ImageEditTool(super.offer);

  @override
  String get name => imageToolName;

  @override
  ToolGroup get group => ToolGroup.documents;

  @override
  bool get offered => offer.caps.media;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.editingAnImage);

  @override
  String get description =>
      "Identify and edit images in-process with nothing to install. Convert, "
      "resize, crop or rotate an image.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [for (final op in ImageOp.values) op.action],
        "description": "What to do with the image.",
      },
      "path": {"type": "string", "description": "The image to read."},
      "output": {
        "type": "string",
        "description": "The file to write: everything but identify.",
      },
      "format": {
        "type": "string",
        "description":
            "Output format such as png, jpeg, webp or gif; default follows output's extension.",
      },
      "quality": {
        "type": "integer",
        "description": "Encoder quality, 1-100, for lossy formats.",
      },
      "width": {
        "type": "integer",
        "description": "Target width: resize, crop.",
      },
      "height": {
        "type": "integer",
        "description": "Target height: resize, crop.",
      },
      "fit": {
        "type": "string",
        "enum": ["inside", "fill"],
        "description":
            "How resize meets width and height: inside keeps the aspect ratio "
            "within both, fill stretches. Default inside.",
      },
      "x": {
        "type": "integer",
        "description": "Left edge: crop; default 0 or centred.",
      },
      "y": {
        "type": "integer",
        "description": "Top edge: crop; default 0 or centred.",
      },
      "degrees": {
        "type": "number",
        "description": "Rotation clockwise in degrees: rotate.",
      },
      "background": {
        "type": "string",
        "description":
            "Colour for uncovered corners, such as none, white or #000000.",
      },
    },
    "required": ["action"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final actions = [for (final op in ImageOp.values) op.action];
    final parsed = parseAction(call, imageToolName, actions);
    if (parsed.refusal case final refusal?) {
      yield* toolRejected(call, refusal);
      return;
    }
    final args = parsed.args;
    final action = parsed.action;
    yield toolCalled(
      call,
      argString(args, "path") ?? argString(args, "output") ?? action,
    );

    final path = pathArg(args, "path", turn);
    if (path == null) {
      yield toolFailed(
        call,
        "The $imageToolName tool needs a path to $action.",
      );
      return;
    }
    if (action == "identify") {
      yield* runMedia(
        call: call,
        turn: turn,
        op: ImageOp.identify.op,
        args: shimArgs(args, {"path": path}),
        gatePath: path,
        writes: false,
      );
      return;
    }
    final output = pathArg(args, "output", turn);
    if (output == null) {
      yield toolFailed(
        call,
        "The $imageToolName tool needs an output to $action.",
      );
      return;
    }
    if (action == "rotate" && args["degrees"] is! num) {
      yield toolFailed(
        call,
        "The $imageToolName tool needs degrees to rotate.",
      );
      return;
    }
    final problem = await unreachable(turn, path);
    if (problem != null) {
      yield toolFailed(call, problem);
      return;
    }
    yield* runMedia(
      call: call,
      turn: turn,
      op: ImageOp.values.byName(action).op,
      args: shimArgs(args, {"path": path, "output": output}),
      gatePath: output,
      attach: 1,
    );
  }
}
