import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "image_edit_tool.dart";
import "media_call.dart";
import "reach.dart";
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

/// Work with PDF files in-process, with nothing to install.
class PdfTool extends MediaToolBase {
  PdfTool(super.offer);

  @override
  String get name => pdfToolName;

  @override
  ToolGroup get group => ToolGroup.documents;

  @override
  bool get offered => offer.caps.media;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.workingWithAPdf);

  @override
  String get description =>
      "Work with PDF files in-process with nothing to install. Read a PDF's "
      "information or text, render its pages as images, or merge PDFs.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [for (final op in PdfOp.values) op.action],
        "description": "What to do with the PDF.",
      },
      "path": {
        "type": "string",
        "description": "The PDF to read: info, extract_text, render.",
      },
      "inputs": {
        "type": "array",
        "items": {"type": "string"},
        "description": "The PDFs to combine, in order: merge.",
      },
      "output": {"type": "string", "description": "The file to write: merge."},
      "out_dir": {
        "type": "string",
        "description":
            "The directory to write into: render writes page-<n>.<format>.",
      },
      "pages": {
        "type": "string",
        "description":
            "Pages to take, 1-based, such as \"1-3,5\"; default is every page "
            "for extract_text and page 1 for render.",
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
    },
    "required": ["action"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final actions = [for (final op in PdfOp.values) op.action];
    final parsed = parseAction(call, pdfToolName, actions);
    if (parsed.refusal case final refusal?) {
      yield* toolRejected(call, refusal);
      return;
    }
    final args = parsed.args;
    final action = parsed.action;
    final label = switch (action) {
      "merge" => argString(args, "output"),
      _ => argString(args, "path") ?? argString(args, "output"),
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
        final path = pathArg(args, "path", turn);
        if (path == null) {
          yield toolFailed(call, "The $pdfToolName tool needs a path.");
          return;
        }
        yield* runMedia(
          call: call,
          turn: turn,
          op: action == "info" ? PdfOp.info.op : PdfOp.extractText.op,
          args: shimArgs(args, {"path": path}),
          gatePath: path,
          word: word,
          writes: false,
        );
      case "render":
        final path = pathArg(args, "path", turn);
        final outDir = pathArg(args, "out_dir", turn);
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
          args: shimArgs(args, {"path": path, "out_dir": outDir}),
          gatePath: outDir,
          attach: 4,
        );
      case "merge":
        final inputs = [
          for (final raw in stringListArg(args["inputs"]) ?? const <String>[])
            turn.resolvePath(raw),
        ];
        final output = pathArg(args, "output", turn);
        if (inputs.length < 2 || output == null) {
          yield toolFailed(
            call,
            "The $pdfToolName tool needs inputs (two or more PDFs) and an "
            "output to merge.",
          );
          return;
        }
        final problem = await unreachableAll(turn, inputs);
        if (problem != null) {
          yield toolFailed(call, problem);
          return;
        }
        yield* runMedia(
          call: call,
          turn: turn,
          op: PdfOp.merge.op,
          args: shimArgs(args, {"inputs": inputs, "output": output}),
          gatePath: output,
        );
    }
  }
}
