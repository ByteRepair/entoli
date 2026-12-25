import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "image_edit_tool.dart";
import "media_call.dart";
import "turn.dart";

/// The document tools, opened by the `documents` skill: PDFs and image editing.
class DocumentsScope extends ToolScope {
  const DocumentsScope();

  @override
  String get skill => "documents";

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    PdfTool(offer),
    ImageEditTool(offer),
  ];
}

/// The pages of [result] to show the model as images: rendered pages, first
/// four, since a long document's whole render is no request's to carry.
List<String> _rendered(Object? result) => [
  for (final path in filesOf(result).take(4))
    if (path.endsWith(".png") || path.endsWith(".jpg")) path,
];

/// Work with PDF files in-process, with nothing to install. Actions cover what
/// an ordinary task asks of a PDF; encryption, signing and JavaScript are not
/// supported.
class PdfTool extends MediaToolBase {
  PdfTool(super.offer);

  @override
  String get name => pdfToolName;

  @override
  ToolGroup get group => ToolGroup.documents;

  @override
  bool get offered => offer.caps.documents;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.workingWithAPdf);

  @override
  MediaPorts? portOf(Turn turn) => turn.pdfTools;

  @override
  String get description =>
      "Work with PDF files. Runs in-process with nothing to install. "
      "Actions: info (page count, page sizes, metadata, form fields and their "
      "values), extract_text (pages as text), render (pages to PNG or JPEG "
      "images), merge (combine PDFs), split (one PDF into pages), fill_form "
      "(fill form fields and save), create (make a PDF from text and images with "
      "standard fonts). No encryption, digital signatures or JavaScript: a "
      "protected PDF is refused.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [
          "info",
          "extract_text",
          "render",
          "merge",
          "split",
          "fill_form",
          "create",
        ],
        "description": "What to do with the PDF.",
      },
      "path": {
        "type": "string",
        "description":
            "The PDF to read or change: info, extract_text, render, split, "
            "fill_form.",
      },
      "inputs": {
        "type": "array",
        "items": {"type": "string"},
        "description": "The PDFs to combine, in order: merge.",
      },
      "output": {
        "type": "string",
        "description": "The file to write: merge, fill_form, create.",
      },
      "out_dir": {
        "type": "string",
        "description":
            "The directory to write into: render writes page-<n>.<format>, "
            "split writes page-<n>.pdf.",
      },
      "pages": {
        "type": "string",
        "description":
            "Pages to take, 1-based, such as \"1-3,5\"; default is every page "
            "for extract_text and page 1 for render. split makes one file per "
            "selected page.",
      },
      "dpi": {
        "type": "integer",
        "description": "Render resolution, 72-600; default 150.",
      },
      "format": {
        "type": "string",
        "enum": ["png", "jpeg"],
        "description": "Render format; default png.",
      },
      "fields": {
        "type": "object",
        "additionalProperties": {"type": "string"},
        "description": "Form field names and the values to set: fill_form.",
      },
      "flatten": {
        "type": "boolean",
        "description": "Draw the filled values into the page: fill_form.",
      },
      "layout": {
        "type": "array",
        "description":
            "Pages to create: create. Each is {width, height, items}, sizes in "
            "points (default page 612x792). An item is {\"type\":\"text\", "
            "\"text\", \"x\", \"y\", \"size\", \"font\"} or {\"type\":\"image\", "
            "\"path\", \"x\", \"y\", \"width\", \"height\"}. y is the baseline "
            "for text and the top edge for an image.",
        "items": {"type": "object"},
      },
    },
    "required": ["action"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final args = decodeArgs(call.argumentsJson);
    final action = stringArg(call.argumentsJson, "action");
    const actions = {
      "info",
      "extract_text",
      "render",
      "merge",
      "split",
      "fill_form",
      "create",
    };
    if (args == null || action == null || !actions.contains(action)) {
      yield* toolRejected(
        call,
        'The $pdfToolName tool takes {"action": one of '
        '${actions.map((a) => '"$a"').join(", ")}, ...}.',
      );
      return;
    }
    final label = switch (action) {
      "merge" => stringArg(call.argumentsJson, "output"),
      _ =>
        stringArg(call.argumentsJson, "path") ??
            stringArg(call.argumentsJson, "output"),
    };
    yield toolCalled(call, label ?? action);

    Future<String> word(Object? result) async {
      if (action == "extract_text" &&
          result is Map &&
          result["text"] is String) {
        return result["text"] as String;
      }
      return const JsonEncoder.withIndent("  ").convert(result);
    }

    switch (action) {
      case "info":
      case "extract_text":
        final path = pathArg(call, "path", turn);
        if (path == null) {
          yield toolFailed(call, "The $pdfToolName tool needs a path.");
          return;
        }
        final op = action == "info" ? PdfOp.info.op : PdfOp.extractText.op;
        yield* runMedia(
          call: call,
          turn: turn,
          op: op,
          args: request(call, {"path": path}),
          gatePath: path,
          word: word,
        );
      case "render":
        final path = pathArg(call, "path", turn);
        final outDir = pathArg(call, "out_dir", turn);
        if (path == null || outDir == null) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs path and out_dir to render.",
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
          op: PdfOp.render.op,
          args: request(call, {"path": path, "out_dir": outDir}),
          gatePath: outDir,
          ruleSubject: outDir,
          word: word,
          attach: _rendered,
        );
      case "merge":
        final inputs = [
          for (final raw in _stringList(args["inputs"]) ?? const <String>[])
            turn.resolvePath(raw),
        ];
        final output = pathArg(call, "output", turn);
        if (inputs.length < 2 || output == null) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs inputs (two or more PDFs) and an "
            "output to merge.",
          );
          return;
        }
        for (final input in inputs) {
          final problem = await unreachable(turn, input);
          if (problem != null) {
            yield toolFailed(call, problem);
            return;
          }
        }
        yield* runMedia(
          call: call,
          turn: turn,
          op: PdfOp.merge.op,
          args: {"inputs": inputs, "output": output},
          gatePath: output,
          ruleSubject: output,
          word: word,
        );
      case "split":
        final path = pathArg(call, "path", turn);
        final outDir = pathArg(call, "out_dir", turn);
        if (path == null || outDir == null) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs path and out_dir to split.",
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
          op: PdfOp.split.op,
          args: request(call, {"path": path, "out_dir": outDir}),
          gatePath: outDir,
          ruleSubject: outDir,
          word: word,
        );
      case "fill_form":
        final path = pathArg(call, "path", turn);
        final output = pathArg(call, "output", turn);
        final fields = args["fields"];
        if (path == null ||
            output == null ||
            fields is! Map ||
            fields.isEmpty) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs path, fields and output to fill_form.",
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
          op: PdfOp.fillForm.op,
          args: request(call, {"path": path, "output": output}),
          gatePath: output,
          ruleSubject: output,
          word: word,
        );
      case "create":
        final output = pathArg(call, "output", turn);
        final layout = args["layout"];
        if (output == null || layout is! List || layout.isEmpty) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs output and layout to create a PDF.",
          );
          return;
        }
        final pages = <Map<String, Object?>>[];
        for (final page in layout) {
          if (page is! Map) {
            yield toolFailed(call, "Each layout page must be an object.");
            return;
          }
          final items = <Map<String, Object?>>[];
          final rawItems = page["items"];
          if (rawItems is List) {
            for (final item in rawItems) {
              if (item is! Map) {
                yield toolFailed(call, "Each layout item must be an object.");
                return;
              }
              final copy = <String, Object?>{
                for (final MapEntry(:key, :value) in item.entries)
                  key as String: value,
              };
              if (copy["type"] == "image" && copy["path"] is String) {
                final image = turn.resolvePath(copy["path"] as String);
                final problem = await unreachable(turn, image);
                if (problem != null) {
                  yield toolFailed(call, problem);
                  return;
                }
                copy["path"] = image;
              }
              items.add(copy);
            }
          }
          pages.add({
            if (page["width"] != null) "width": page["width"],
            if (page["height"] != null) "height": page["height"],
            "items": items,
          });
        }
        yield* runMedia(
          call: call,
          turn: turn,
          op: PdfOp.create.op,
          args: {"output": output, "layout": pages},
          gatePath: output,
          ruleSubject: output,
          word: word,
        );
    }
  }
}

List<String>? _stringList(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is String && item.isNotEmpty) item,
      ]
    : null;
