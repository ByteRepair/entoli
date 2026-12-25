import "dart:convert";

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
  bool get offered => offer.caps.imageEditing;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.editingAnImage);

  @override
  MediaPorts? portOf(Turn turn) => turn.imageTools;

  @override
  String get description =>
      "Identify and edit images. Runs in-process with nothing to install. "
      "Actions: identify (format, dimensions, colours, alpha), convert (write "
      "in another format), resize, crop, rotate, composite (lay one image over "
      "another), montage (arrange images in a grid) and strip (remove "
      "metadata).";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [
          "identify",
          "convert",
          "resize",
          "crop",
          "rotate",
          "composite",
          "montage",
          "strip",
        ],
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
    final action = stringArg(call.argumentsJson, "action");
    const actions = {
      "identify",
      "convert",
      "resize",
      "crop",
      "rotate",
      "composite",
      "montage",
      "strip",
    };
    if (args == null || action == null || !actions.contains(action)) {
      yield* toolRejected(
        call,
        'The $imageToolName tool takes {"action": one of '
        '${actions.map((a) => '"$a"').join(", ")}, ...}.',
      );
      return;
    }
    yield toolCalled(
      call,
      stringArg(call.argumentsJson, "path") ??
          stringArg(call.argumentsJson, "output") ??
          action,
    );

    Future<String> word(Object? result) async =>
        const JsonEncoder.withIndent("  ").convert(result);

    Future<String?> unreachableAll(
      List<String> paths, {
      bool write = false,
    }) async {
      for (final path in paths) {
        final problem = await unreachable(turn, path, write: write);
        if (problem != null) return problem;
      }
      return null;
    }

    List<String> outputOf(Object? result) => [
      for (final file in filesOf(result))
        if (file.endsWith(".png") ||
            file.endsWith(".jpg") ||
            file.endsWith(".jpeg") ||
            file.endsWith(".webp") ||
            file.endsWith(".gif"))
          file,
    ];

    if (action == "identify") {
      final path = pathArg(call, "path", turn);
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
        args: {"path": path},
        gatePath: path,
        word: word,
      );
      return;
    }

    final output = pathArg(call, "output", turn);
    if (output == null) {
      yield toolFailed(
        call,
        "The $imageToolName tool needs an output to $action.",
      );
      return;
    }
    final inputs = <String>[];
    if (action == "montage") {
      for (final raw in _stringList(args["inputs"]) ?? const <String>[]) {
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
      final path = pathArg(call, "path", turn);
      if (path == null) {
        yield toolFailed(
          call,
          "The $imageToolName tool needs a path to $action.",
        );
        return;
      }
      inputs.add(path);
      if (action == "composite") {
        final overlay = pathArg(call, "overlay", turn);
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
    final problem = await unreachableAll(inputs);
    if (problem != null) {
      yield toolFailed(call, problem);
      return;
    }

    final args_ = <String, Object?>{
      for (final MapEntry(:key, :value) in args.entries)
        if (!const {
          "action",
          "path",
          "inputs",
          "overlay",
          "output",
          "description",
        }.contains(key))
          key: value,
      "output": output,
      if (action == "montage") "inputs": inputs else "path": inputs[0],
      if (action == "composite") "overlay": inputs[1],
    };
    yield* runMedia(
      call: call,
      turn: turn,
      op: ImageOp.values.byName(action).op,
      args: args_,
      gatePath: output,
      ruleSubject: output,
      word: word,
      attach: outputOf,
    );
  }
}

List<String>? _stringList(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is String && item.isNotEmpty) item,
      ]
    : null;
