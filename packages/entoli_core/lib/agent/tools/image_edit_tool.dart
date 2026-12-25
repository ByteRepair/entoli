import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart";
import "turn.dart";

/// Identify and edit images with the bundled ImageMagick, in-process and with
/// nothing to install.
class ImageEditTool extends MediaToolBase {
  ImageEditTool(super.offer);

  @override
  String get name => imageToolName;

  @override
  ToolGroup get group => ToolGroup.images;

  @override
  bool get offered => offer.caps.media;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.editingAnImage);

  @override
  String get description =>
      "Identify and edit images. Runs in-process with nothing to install. "
      "Actions: identify (format, dimensions, colours, alpha), convert (write "
      "in another format), resize, crop, rotate, composite (lay one image over "
      "another), montage (arrange images in a grid) and strip (remove "
      "metadata).";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [for (final op in ImageOp.values) op.action],
        "description": "What to do with the image.",
      },
      "path": {
        "type": "string",
        "description":
            "The image to read, or the base of a composite: everything but "
            "montage.",
      },
      "inputs": {
        "type": "array",
        "items": {"type": "string"},
        "description": "The images to arrange, in order: montage.",
      },
      "overlay": {
        "type": "string",
        "description": "The image to lay over path: composite.",
      },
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
        "description": "Target width: resize, crop, montage cell.",
      },
      "height": {
        "type": "integer",
        "description": "Target height: resize, crop, montage cell.",
      },
      "fit": {
        "type": "string",
        "enum": ["inside", "outside", "fill", "contain"],
        "description":
            "How resize meets width and height: inside keeps the aspect ratio "
            "within both, outside covers both, fill stretches, contain fits "
            "inside. Default inside.",
      },
      "x": {
        "type": "integer",
        "description": "Left edge: crop, composite; default 0 or centred.",
      },
      "y": {
        "type": "integer",
        "description": "Top edge: crop, composite; default 0 or centred.",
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
      "gravity": {
        "type": "string",
        "enum": [
          "northwest",
          "north",
          "northeast",
          "west",
          "center",
          "east",
          "southwest",
          "south",
          "southeast",
        ],
        "description":
            "Where x and y or the overlay sit: crop, composite; default center for composite.",
      },
      "columns": {
        "type": "integer",
        "description":
            "Tiles per row: montage; default the square root of the count.",
      },
    },
    "required": ["action"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final args = decodeArgs(call.argumentsJson);
    final action = args == null ? null : argString(args, "action");
    final actions = {for (final op in ImageOp.values) op.action};
    if (args == null || action == null || !actions.contains(action)) {
      yield* toolRejected(
        call,
        'The $imageToolName tool takes {"action": one of '
        '${ImageOp.values.map((o) => '"${o.action}"').join(", ")}, ...}.',
      );
      return;
    }
    yield toolCalled(
      call,
      argString(args, "path") ?? argString(args, "output") ?? action,
    );

    if (action == "identify") {
      final path = pathArg(args, "path", turn);
      if (path == null) {
        yield toolFailed(
          call,
          "The $imageToolName tool needs a path to identify.",
        );
        return;
      }
      yield* runMedia(
        call: call,
        turn: turn,
        op: ImageOp.identify.op,
        args: shimArgs(args, {"path": path}),
        gatePath: path,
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
    final inputs = <String>[];
    if (action == "montage") {
      for (final raw in stringListArg(args["inputs"]) ?? const <String>[]) {
        inputs.add(turn.resolvePath(raw));
      }
      if (inputs.isEmpty) {
        yield toolFailed(
          call,
          "The $imageToolName tool needs inputs to montage.",
        );
        return;
      }
    } else {
      final path = pathArg(args, "path", turn);
      if (path == null) {
        yield toolFailed(
          call,
          "The $imageToolName tool needs a path to $action.",
        );
        return;
      }
      inputs.add(path);
      if (action == "composite") {
        final overlay = pathArg(args, "overlay", turn);
        if (overlay == null) {
          yield toolFailed(
            call,
            "The $imageToolName tool needs overlay to composite.",
          );
          return;
        }
        inputs.add(overlay);
      }
    }
    final problem = await unreachableAll(turn, inputs);
    if (problem != null) {
      yield toolFailed(call, problem);
      return;
    }

    yield* runMedia(
      call: call,
      turn: turn,
      op: ImageOp.values.byName(action).op,
      args: shimArgs(args, {
        "output": output,
        if (action == "montage") "inputs": inputs else "path": inputs[0],
        if (action == "composite") "overlay": inputs[1],
      }),
      gatePath: output,
      attach: 1,
    );
  }
}
