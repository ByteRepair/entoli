import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/media_tool.dart";
import "package:entoli_core/agent/tools/pdf_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/media_tools.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "../../harness.dart" show waitFor;
import "builtin_fakes.dart";

class _FakeCall implements MediaCall {
  _FakeCall(this.outcome, {this.onCancel});

  @override
  final Future<MediaOutcome> outcome;
  final void Function()? onCancel;
  int cancels = 0;

  @override
  void cancel() {
    cancels++;
    onCancel?.call();
  }
}

/// The one port all three tools run through, recording what was asked.
class _FakePort implements MediaPorts {
  final calls = <(String, Map<String, Object?>)>[];
  MediaOutcome outcome = const MediaOutcome.ok(<String, Object?>{});
  Future<MediaOutcome> Function(String op, Map<String, Object?> args)? onCall;
  void Function()? onCancel;

  @override
  MediaCall call(String op, Map<String, Object?> args) {
    calls.add((op, Map.of(args)));
    return _FakeCall(
      onCall?.call(op, args) ?? Future.value(outcome),
      onCancel: onCancel,
    );
  }
}

class _Turn {
  _Turn(this.agent, this.workspace, this.port, this.asked, this.saved);

  final BuiltinAgent agent;
  final String workspace;
  final _FakePort port;
  final List<ToolApproval> asked;
  final List<(String, Uint8List)> saved;

  String path(String name) => p.join(workspace, name);

  String write(String path, [List<int> bytes = const [1, 2, 3]]) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return path;
  }
}

String _outsidePath([String name = "outside"]) {
  final dir = Directory.systemTemp.createTempSync("agent-media-outside");
  addTearDown(() => dir.deleteSync(recursive: true));
  return p.join(dir.path, name);
}

LlmCompletion _rawCall(String tool, String argumentsJson) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [
      LlmToolCall(id: "raw-1", name: tool, argumentsJson: argumentsJson),
    ],
  ),
);

const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0];

void main() {
  _Turn agentTurn(
    FakeLlmClient client, {
    BuiltinSession? session,
    bool port = true,
    bool media = true,
    bool seesImages = true,
    bool savesResources = true,
    ApproveMode approveMode = ApproveMode.never,
    StandingPermissions policy = const StandingPermissions(),
    ApprovalResponse answer = ApprovalResponse.allow,
  }) {
    final root = Directory.systemTemp.createTempSync("agent-media-test");
    addTearDown(() => root.deleteSync(recursive: true));
    final workspace = p.join(root.path, "chats", "chat-1");
    Directory(workspace).createSync(recursive: true);
    final project = p.join(root.path, "project");
    Directory(project).createSync(recursive: true);
    final port_ = _FakePort();
    final asked = <ToolApproval>[];
    final saved = <(String, Uint8List)>[];
    final agent = BuiltinAgent(
      fs: const LocalFileSystem(),
      session: session ?? sessionOpening(const DocumentsScope()),
      client: client,
      shell: FakeShell((_) => ok(""), canRunCommands: true),
      workspace: workspace,
      projectWorkspace: project,
      model: "fake-model",
      approveMode: approveMode,
      approve: (approval) async {
        asked.add(approval);
        return answer;
      },
      answer: (request) => Future.value(request.unanswered),
      caps: AgentCapabilities.forTurn(
        commands: true,
        disabled: const {},
        media: media,
      ),
      mediaTools: port ? port_ : null,
      seesImages: seesImages,
      policy: () async => policy,
      saveResource: savesResources
          ? (filename, bytes) async {
              saved.add((filename, bytes));
              return "res-$filename";
            }
          : null,
    );
    return _Turn(agent, workspace, port_, asked, saved);
  }

  FakeLlmClient clientCalling(String tool, Map<String, Object?> args) =>
      FakeLlmClient([
        [fileCall(tool, args)],
        [saidOnly("done")],
      ]);

  List<String> offered(FakeLlmClient client) => [
    for (final tool in client.calls.first.tools) tool.name,
  ];

  Future<List<AgentEvent>> runTurn(_Turn t) =>
      t.agent.run(userMessage("go")).toList();

  Future<ToolResult> single(_Turn t) async {
    final events = await runTurn(t);
    return events.whereType<ToolResultEvent>().single.result;
  }

  group("what is offered", () {
    test("the tools ride the port and their skill", () async {
      final docs = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await runTurn(agentTurn(docs));
      expect(offered(docs), containsAll([pdfToolName, imageToolName]));
      expect(offered(docs), isNot(contains(mediaToolName)));

      final mediaClient = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await runTurn(
        agentTurn(mediaClient, session: sessionOpening(const MediaScope())),
      );
      expect(offered(mediaClient), contains(mediaToolName));
      expect(offered(mediaClient), isNot(contains(pdfToolName)));

      final closed = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await runTurn(agentTurn(closed, session: BuiltinSession()));
      expect(offered(closed), isNot(contains(pdfToolName)));
      expect(offered(closed), isNot(contains(imageToolName)));
    });

    test("no port, no tools even with the skill open", () async {
      final client = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await runTurn(agentTurn(client, port: false));
      expect(offered(client), isNot(contains(pdfToolName)));
      expect(offered(client), isNot(contains(imageToolName)));
    });

    test("the three tools are grouped for the agent editor", () {
      final tools = {
        for (final tool in agentTools(const ToolOffer())) tool.name: tool,
      };
      expect(tools[pdfToolName]?.group, ToolGroup.documents);
      expect(tools[mediaToolName]?.group, ToolGroup.media);
      expect(tools[imageToolName]?.group, ToolGroup.images);
    });
  });

  group("argument validation", () {
    test("every pdf action refuses what it cannot run", () async {
      final cases = <(String, Map<String, Object?>)>[
        (
          'The pdf tool takes {"action": one of',
          {"action": "explode", "path": "doc.pdf"},
        ),
        ("The pdf tool needs a path.", {"action": "info"}),
        ("The pdf tool needs a path.", {"action": "extract_text"}),
        (
          "The pdf tool needs path and out_dir to render.",
          {"action": "render", "path": "doc.pdf"},
        ),
        (
          "The pdf tool needs inputs (two or more PDFs) and an output",
          {
            "action": "merge",
            "inputs": ["a.pdf"],
            "output": "all.pdf",
          },
        ),
        (
          "The pdf tool needs inputs (two or more PDFs) and an output",
          {
            "action": "merge",
            "inputs": ["a.pdf", "b.pdf"],
          },
        ),
        (
          "The pdf tool needs path and out_dir to split.",
          {"action": "split", "path": "doc.pdf"},
        ),
        (
          "The pdf tool needs path, fields and output to fill_form.",
          {
            "action": "fill_form",
            "path": "doc.pdf",
            "fields": <String, String>{},
          },
        ),
        (
          "The pdf tool needs output and layout to create a PDF.",
          {"action": "create", "output": "made.pdf"},
        ),
        (
          "Each layout page must be an object.",
          {
            "action": "create",
            "output": "made.pdf",
            "layout": ["not a page"],
          },
        ),
        (
          "Each layout item must be an object.",
          {
            "action": "create",
            "output": "made.pdf",
            "layout": [
              {
                "items": ["not an item"],
              },
            ],
          },
        ),
      ];
      for (final (message, args) in cases) {
        final client = clientCalling(pdfToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.returnCode, -1, reason: "$args");
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.port.calls, isEmpty, reason: "$args");
      }
    });

    test("arguments that are not a JSON object are refused", () async {
      final client = FakeLlmClient([
        [_rawCall(pdfToolName, "[1,2]")],
        [saidOnly("done")],
      ]);
      final t = agentTurn(client);
      final result = await single(t);
      expect(
        result.exceptionInfo,
        contains('The pdf tool takes {"action": one of'),
      );
      expect(t.port.calls, isEmpty);
    });

    test("every media action refuses what it cannot run", () async {
      final cases = <(String, Map<String, Object?>)>[
        (
          'The media tool takes {"action": one of',
          {"action": "explode", "path": "clip.mp4"},
        ),
        ("The media tool needs a path to probe.", {"action": "probe"}),
        (
          "The media tool needs inputs (two or more files) and an output to concat.",
          {
            "action": "concat",
            "inputs": ["a.mp4"],
            "output": "all.mp4",
          },
        ),
        (
          "The media tool needs path and output to convert.",
          {"action": "convert", "path": "clip.mp4"},
        ),
        (
          "The media tool needs path and output to extract_audio.",
          {"action": "extract_audio", "output": "out.wav"},
        ),
        (
          "The media tool needs path and output to thumbnail.",
          {"action": "thumbnail", "path": "clip.mp4"},
        ),
      ];
      for (final (message, args) in cases) {
        final client = clientCalling(mediaToolName, args);
        final t = agentTurn(
          client,
          session: sessionOpening(const MediaScope()),
        );
        final result = await single(t);
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.port.calls, isEmpty, reason: "$args");
      }
    });

    test("every image action refuses what it cannot run", () async {
      final cases = <(String, Map<String, Object?>)>[
        (
          'The image_edit tool takes {"action": one of',
          {"action": "explode", "path": "pic.png"},
        ),
        (
          "The image_edit tool needs a path to identify.",
          {"action": "identify"},
        ),
        (
          "The image_edit tool needs a path to convert.",
          {"action": "convert", "output": "pic.jpg"},
        ),
        (
          "The image_edit tool needs an output to resize.",
          {"action": "resize", "path": "pic.png"},
        ),
        (
          "The image_edit tool needs inputs to montage.",
          {"action": "montage", "output": "grid.png"},
        ),
        (
          "The image_edit tool needs overlay to composite.",
          {"action": "composite", "path": "pic.png", "output": "both.png"},
        ),
      ];
      for (final (message, args) in cases) {
        final client = clientCalling(imageToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.port.calls, isEmpty, reason: "$args");
      }
    });
  });

  group("the operations the tools call", () {
    test("every pdf action runs its operation", () async {
      final cases = <(String, Map<String, Object?>)>[
        (PdfOp.info.op, {"action": "info", "path": "doc.pdf"}),
        (PdfOp.extractText.op, {"action": "extract_text", "path": "doc.pdf"}),
        (
          PdfOp.render.op,
          {"action": "render", "path": "doc.pdf", "out_dir": "pages"},
        ),
        (
          PdfOp.merge.op,
          {
            "action": "merge",
            "inputs": ["a.pdf", "b.pdf"],
            "output": "all.pdf",
          },
        ),
        (
          PdfOp.split.op,
          {"action": "split", "path": "doc.pdf", "out_dir": "pages"},
        ),
        (
          PdfOp.fillForm.op,
          {
            "action": "fill_form",
            "path": "doc.pdf",
            "fields": {"name": "Ada"},
            "output": "filled.pdf",
          },
        ),
        (
          PdfOp.create.op,
          {
            "action": "create",
            "output": "made.pdf",
            "layout": [
              {
                "items": [
                  {"type": "text", "text": "Hi", "x": 72, "y": 72},
                ],
              },
            ],
          },
        ),
      ];
      for (final (op, args) in cases) {
        final client = clientCalling(pdfToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.port.calls.single.$1, op, reason: "$args");
      }
    });

    test("every media action runs its operation", () async {
      final cases = <(String, Map<String, Object?>)>[
        (MediaOp.probe.op, {"action": "probe", "path": "clip.mp4"}),
        (
          MediaOp.convert.op,
          {
            "action": "convert",
            "path": "clip.mp4",
            "output": "out.webm",
            "crf": 28,
          },
        ),
        (
          MediaOp.extractAudio.op,
          {"action": "extract_audio", "path": "clip.mp4", "output": "out.wav"},
        ),
        (
          MediaOp.thumbnail.op,
          {
            "action": "thumbnail",
            "path": "clip.mp4",
            "output": "thumb.png",
            "time": 2,
          },
        ),
        (
          MediaOp.concat.op,
          {
            "action": "concat",
            "inputs": ["a.mp4", "b.mp4"],
            "output": "all.mp4",
          },
        ),
      ];
      for (final (op, args) in cases) {
        final client = clientCalling(mediaToolName, args);
        final t = agentTurn(
          client,
          session: sessionOpening(const MediaScope()),
        );
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.port.calls.single.$1, op, reason: "$args");
      }
    });

    test("every image action runs its operation", () async {
      final cases = <(String, Map<String, Object?>)>[
        (ImageOp.identify.op, {"action": "identify", "path": "pic.png"}),
        (
          ImageOp.convert.op,
          {"action": "convert", "path": "pic.png", "output": "pic.jpg"},
        ),
        (
          ImageOp.resize.op,
          {
            "action": "resize",
            "path": "pic.png",
            "output": "small.png",
            "width": 16,
          },
        ),
        (
          ImageOp.crop.op,
          {
            "action": "crop",
            "path": "pic.png",
            "output": "cut.png",
            "width": 8,
            "height": 8,
          },
        ),
        (
          ImageOp.rotate.op,
          {"action": "rotate", "path": "pic.png", "output": "turned.png"},
        ),
        (
          ImageOp.composite.op,
          {
            "action": "composite",
            "path": "pic.png",
            "overlay": "mark.png",
            "output": "both.png",
          },
        ),
        (
          ImageOp.montage.op,
          {
            "action": "montage",
            "inputs": ["a.png", "b.png"],
            "output": "grid.png",
          },
        ),
        (
          ImageOp.strip.op,
          {"action": "strip", "path": "pic.png", "output": "clean.png"},
        ),
      ];
      for (final (op, args) in cases) {
        final client = clientCalling(imageToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.port.calls.single.$1, op, reason: "$args");
      }
    });

    test("paths resolve and the model's options reach the shim", () async {
      final merge = clientCalling(pdfToolName, {
        "action": "merge",
        "inputs": ["a.pdf", "b.pdf"],
        "output": "all.pdf",
      });
      final a = agentTurn(merge);
      await single(a);
      expect(a.port.calls.single.$2["inputs"], [
        a.path("a.pdf"),
        a.path("b.pdf"),
      ]);
      expect(a.port.calls.single.$2["output"], a.path("all.pdf"));

      final convert = clientCalling(mediaToolName, {
        "action": "convert",
        "path": "clip.mp4",
        "output": "out.webm",
        "crf": 28,
      });
      final b = agentTurn(convert, session: sessionOpening(const MediaScope()));
      await single(b);
      expect(b.port.calls.single.$2["path"], b.path("clip.mp4"));
      expect(b.port.calls.single.$2["crf"], 28);
    });

    test(
      "extract_text answers the text itself, and a shim error fails",
      () async {
        final text = clientCalling(pdfToolName, {
          "action": "extract_text",
          "path": "doc.pdf",
        });
        final a = agentTurn(text);
        a.port.outcome = const MediaOutcome.ok({"text": "Hello pages"});
        expect((await single(a)).output, "Hello pages");

        final failed = clientCalling(pdfToolName, {
          "action": "info",
          "path": "doc.pdf",
        });
        final b = agentTurn(failed);
        b.port.outcome = const MediaOutcome.failed("cannot open the PDF");
        final result = await single(b);
        expect(result.returnCode, -1);
        expect(result.exceptionInfo, "cannot open the PDF");
      },
    );
  });

  group("paths and the gate", () {
    test("a read rule sees the input path", () async {
      final path = _outsidePath("secret.mp4");
      final client = clientCalling(mediaToolName, {
        "action": "probe",
        "path": path,
      });
      final t = agentTurn(
        client,
        session: sessionOpening(const MediaScope()),
        policy: StandingPermissions(
          permissions: [
            PermissionRule(
              tool: mediaToolName,
              pattern: path,
              decision: PermissionDecision.deny,
            ),
          ],
        ),
      );
      t.write(path);
      final result = await single(t);
      expect(result.exceptionInfo, contains("Denied by a permission rule"));
      expect(result.decidedBy, PermissionSource.rule);
      expect(t.port.calls, isEmpty);
    });

    test("a deny rule on the output refuses the write", () async {
      final outDir = _outsidePath("export");
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": outDir,
      });
      final t = agentTurn(
        client,
        policy: StandingPermissions(
          permissions: [
            PermissionRule(
              tool: pdfToolName,
              pattern: outDir,
              decision: PermissionDecision.deny,
            ),
          ],
        ),
      );
      t.write(t.path("doc.pdf"));
      final result = await single(t);
      expect(result.exceptionInfo, contains("Denied by a permission rule"));
      expect(t.port.calls, isEmpty);
    });

    test(
      "a path outside the workspaces is refused before any work runs",
      () async {
        for (final (tool, scope, args)
            in <(String, BuiltinSession, Map<String, Object?>)>[
              (
                pdfToolName,
                sessionOpening(const DocumentsScope()),
                {"action": "render", "out_dir": "pages"},
              ),
              (
                mediaToolName,
                sessionOpening(const MediaScope()),
                {"action": "convert", "output": "out.mp4"},
              ),
              (
                imageToolName,
                sessionOpening(const DocumentsScope()),
                {"action": "resize", "output": "out.png"},
              ),
            ]) {
          final path = _outsidePath("outside");
          final client = clientCalling(tool, {...args, "path": path});
          final t = agentTurn(client, session: scope);
          t.write(path);
          final result = await single(t);
          expect(result.exceptionInfo, contains("outside the workspaces"));
          expect(t.port.calls, isEmpty, reason: tool);
          expect(t.asked, isEmpty, reason: tool);
        }
      },
    );
  });

  group("images shown to the model", () {
    test("rendered pages attach, first four files, images only", () async {
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": "pages",
      });
      final t = agentTurn(client);
      t.write(t.path("doc.pdf"));
      t.port.outcome = MediaOutcome.ok({
        "files": [
          t.write(t.path("pages/page-1.png"), _png),
          t.write(t.path("pages/page-2.jpg"), _jpeg),
          t.write(t.path("pages/notes.txt"), "notes".codeUnits),
          t.path("pages/missing.png"),
          t.write(t.path("pages/page-5.png"), _png),
        ],
      });
      final events = await runTurn(t);
      expect(events.whereType<ImageEvent>().map((e) => e.part.filename), [
        "page-1.png",
        "page-2.jpg",
      ]);
      expect(t.saved.map((e) => e.$1), ["page-1.png", "page-2.jpg"]);
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, 0);
    });

    test("no images where the model does not see", () async {
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": "pages",
      });
      final t = agentTurn(client, seesImages: false);
      t.write(t.path("doc.pdf"));
      t.port.outcome = MediaOutcome.ok({
        "files": [t.write(t.path("pages/page-1.png"), _png)],
      });
      final events = await runTurn(t);
      expect(events.whereType<ImageEvent>(), isEmpty);
    });

    test("an edited image attaches the same way", () async {
      final client = clientCalling(imageToolName, {
        "action": "resize",
        "path": "pic.png",
        "output": "small.png",
      });
      final t = agentTurn(client);
      t.port.outcome = MediaOutcome.ok({
        "files": [t.write(t.path("small.png"), _png)],
      });
      final events = await runTurn(t);
      expect(events.whereType<ImageEvent>().map((e) => e.part.filename), [
        "small.png",
      ]);
    });
  });

  group("stopping", () {
    test("a stopped outcome reads as stopped", () async {
      final client = clientCalling(mediaToolName, {
        "action": "probe",
        "path": "clip.mp4",
      });
      final t = agentTurn(client, session: sessionOpening(const MediaScope()));
      t.port.outcome = const MediaOutcome.stopped();
      final result = await single(t);
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, "Stopped.");
    });

    test("stopping the turn cancels the call that is running", () async {
      final client = clientCalling(pdfToolName, {
        "action": "info",
        "path": "doc.pdf",
      });
      final t = agentTurn(client);
      t.write(t.path("doc.pdf"));
      final pending = Completer<MediaOutcome>();
      var cancelled = false;
      t.port.onCall = (_, _) => pending.future;
      t.port.onCancel = () => cancelled = true;
      final events = <AgentEvent>[];
      final done = t.agent.run(userMessage("go")).forEach(events.add);
      await waitFor(() => t.port.calls.isNotEmpty, what: "the call to start");
      await t.agent.cancel();
      await done;
      expect(cancelled, isTrue);
      expect(t.port.calls.single.$1, PdfOp.info.op);
      expect(events.last, isA<DoneEvent>());
    });
  });
}
