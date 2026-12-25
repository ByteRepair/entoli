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

/// One port for all three interfaces, recording what the tools asked it to
/// run; each test hands its own so the calls can be told apart.
class _FakePort implements PdfTools, MediaTools, ImageTools {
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
  _Turn(
    this.agent,
    this.root,
    this.workspace,
    this.project,
    this.pdf,
    this.media,
    this.image,
    this.asked,
    this.saved,
  );

  final BuiltinAgent agent;
  final String root;
  final String workspace;
  final String project;
  final _FakePort pdf;
  final _FakePort media;
  final _FakePort image;
  final List<ToolApproval> asked;
  final List<(String, Uint8List)> saved;

  String path(String name) => p.join(workspace, name);

  /// A path outside both workspaces: under the test's own root, not the chat's
  /// or the project's.
  String outside(String name) => p.join(root, "outside", name);

  String write(String path, [List<int> bytes = const [137, 80, 78, 71]]) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return path;
  }
}

/// A path outside every workspace a turn is given, under a directory of its
/// own torn down with the test.
String _outsidePath([String name = "outside"]) {
  final dir = Directory.systemTemp.createTempSync("agent-media-outside");
  addTearDown(() => dir.deleteSync(recursive: true));
  return p.join(dir.path, name);
}

LlmCompletion _rawCall(
  String tool,
  String argumentsJson, {
  String id = "raw-1",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [LlmToolCall(id: id, name: tool, argumentsJson: argumentsJson)],
  ),
);

void main() {
  _Turn agentTurn(
    FakeLlmClient client, {
    BuiltinSession? session,
    bool pdfPort = true,
    bool mediaPort = true,
    bool imagePort = true,
    bool documents = true,
    bool media = true,
    bool imageEditing = true,
    bool seesImages = true,
    bool savesResources = true,
    ApproveMode approveMode = ApproveMode.never,
    StandingPermissions policy = const StandingPermissions(),
    ApprovalResponse answer = ApprovalResponse.allow,
    bool oneShot = false,
  }) {
    final root = Directory.systemTemp.createTempSync("agent-media-test");
    addTearDown(() => root.deleteSync(recursive: true));
    final workspace = p.join(root.path, "chats", "chat-1");
    Directory(workspace).createSync(recursive: true);
    final project = p.join(root.path, "project");
    Directory(project).createSync(recursive: true);
    final pdf = _FakePort();
    final mediaPort_ = _FakePort();
    final image = _FakePort();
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
        documents: documents,
        media: media,
        imageEditing: imageEditing,
      ),
      pdfTools: pdfPort ? pdf : null,
      mediaTools: mediaPort ? mediaPort_ : null,
      imageTools: imagePort ? image : null,
      seesImages: seesImages,
      policy: () async => policy,
      saveResource: savesResources
          ? (filename, bytes) async {
              saved.add((filename, bytes));
              return "res-$filename";
            }
          : null,
      oneShot: oneShot,
    );
    return _Turn(
      agent,
      root.path,
      workspace,
      project,
      pdf,
      mediaPort_,
      image,
      asked,
      saved,
    );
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
    test(
      "the documents tools ride a pdf port and the documents skill",
      () async {
        final client = FakeLlmClient([
          [saidOnly("done")],
        ]);
        final t = agentTurn(client);
        await runTurn(t);
        expect(offered(client), containsAll([pdfToolName, imageToolName]));
        expect(offered(client), isNot(contains(mediaToolName)));
      },
    );

    test("no documents skill, no documents tools", () async {
      final client = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final t = agentTurn(client, session: BuiltinSession());
      await runTurn(t);
      expect(offered(client), isNot(contains(pdfToolName)));
      expect(offered(client), isNot(contains(imageToolName)));
    });

    test("no pdf port, no documents tools even with the skill open", () async {
      final client = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final t = agentTurn(client, pdfPort: false, imagePort: false);
      await runTurn(t);
      expect(offered(client), isNot(contains(pdfToolName)));
      expect(offered(client), isNot(contains(imageToolName)));
    });

    test(
      "the image tool needs both the documents skill and its port",
      () async {
        final client = FakeLlmClient([
          [saidOnly("done")],
        ]);
        final t = agentTurn(client, imagePort: false);
        await runTurn(t);
        expect(offered(client), contains(pdfToolName));
        expect(offered(client), isNot(contains(imageToolName)));
      },
    );

    test("the media tool rides a media port and the media skill", () async {
      final open = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final a = agentTurn(open, session: sessionOpening(const MediaScope()));
      await runTurn(a);
      expect(offered(open), contains(mediaToolName));
      expect(offered(open), isNot(contains(pdfToolName)));

      final closed = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final b = agentTurn(closed, session: BuiltinSession());
      await runTurn(b);
      expect(offered(closed), isNot(contains(mediaToolName)));

      final noPort = FakeLlmClient([
        [saidOnly("done")],
      ]);
      final c = agentTurn(
        noPort,
        session: sessionOpening(const MediaScope()),
        mediaPort: false,
      );
      await runTurn(c);
      expect(offered(noPort), isNot(contains(mediaToolName)));
    });

    test("the three tools are grouped for the agent editor", () {
      final tools = {
        for (final tool in agentTools(const ToolOffer())) tool.name: tool,
      };
      expect(tools[pdfToolName]?.group, ToolGroup.documents);
      expect(tools[mediaToolName]?.group, ToolGroup.media);
      expect(tools[imageToolName]?.group, ToolGroup.images);
      expect(tools[pdfToolName]?.id, pdfToolName);
      expect(tools[mediaToolName]?.id, mediaToolName);
      expect(tools[imageToolName]?.id, imageToolName);
    });
  });

  group("action and argument validation", () {
    test("every pdf action refuses what it cannot run", () async {
      final cases = <(Map<String, Object?>, String)>[
        (
          {"action": "explode", "path": "doc.pdf"},
          'The pdf tool takes {"action": one of',
        ),
        ({"action": "info"}, "The pdf tool needs a path."),
        ({"action": "extract_text"}, "The pdf tool needs a path."),
        (
          {"action": "render", "path": "doc.pdf"},
          "The pdf tool needs path and out_dir to render.",
        ),
        (
          {
            "action": "merge",
            "inputs": ["a.pdf"],
            "output": "all.pdf",
          },
          "The pdf tool needs inputs (two or more PDFs) and an output",
        ),
        (
          {
            "action": "merge",
            "inputs": ["a.pdf", "b.pdf"],
          },
          "The pdf tool needs inputs (two or more PDFs) and an output",
        ),
        (
          {"action": "split", "path": "doc.pdf"},
          "The pdf tool needs path and out_dir to split.",
        ),
        (
          {
            "action": "fill_form",
            "path": "doc.pdf",
            "fields": <String, String>{},
          },
          "The pdf tool needs path, fields and output to fill_form.",
        ),
        (
          {"action": "create", "output": "made.pdf"},
          "The pdf tool needs output and layout to create a PDF.",
        ),
        (
          {
            "action": "create",
            "output": "made.pdf",
            "layout": ["not a page"],
          },
          "Each layout page must be an object.",
        ),
        (
          {
            "action": "create",
            "output": "made.pdf",
            "layout": [
              {
                "items": ["not an item"],
              },
            ],
          },
          "Each layout item must be an object.",
        ),
      ];
      for (final (args, message) in cases) {
        final client = clientCalling(pdfToolName, args);
        final t = agentTurn(client);
        final events = await runTurn(t);
        final calls = events.whereType<ToolCallEvent>().toList();
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(calls, hasLength(1), reason: "$args");
        expect(result.returnCode, -1, reason: "$args");
        expect(result.output, "", reason: "$args");
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.pdf.calls, isEmpty, reason: "$args");
      }
    });

    test("a pdf call whose arguments are not JSON is refused", () async {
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
      expect(t.pdf.calls, isEmpty);
    });

    test("every media action refuses what it cannot run", () async {
      final cases = <(Map<String, Object?>, String)>[
        (
          {"action": "explode", "path": "clip.mp4"},
          'The media tool takes {"action": one of',
        ),
        ({"action": "probe"}, "The media tool needs a path to probe."),
        (
          {
            "action": "concat",
            "inputs": ["a.mp4"],
            "output": "all.mp4",
          },
          "The media tool needs inputs (two or more files) and an output to concat.",
        ),
        (
          {"action": "convert", "path": "clip.mp4"},
          "The media tool needs path and output to convert.",
        ),
        (
          {"action": "extract_audio", "output": "out.wav"},
          "The media tool needs path and output to extract_audio.",
        ),
        (
          {"action": "thumbnail", "path": "clip.mp4"},
          "The media tool needs path and output to thumbnail.",
        ),
      ];
      for (final (args, message) in cases) {
        final client = clientCalling(mediaToolName, args);
        final t = agentTurn(
          client,
          session: sessionOpening(const MediaScope()),
        );
        final events = await runTurn(t);
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, -1, reason: "$args");
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.media.calls, isEmpty, reason: "$args");
      }
    });

    test("every image action refuses what it cannot run", () async {
      final cases = <(Map<String, Object?>, String)>[
        (
          {"action": "explode", "path": "pic.png"},
          'The image_edit tool takes {"action": one of',
        ),
        (
          {"action": "identify"},
          "The image_edit tool needs a path to identify.",
        ),
        (
          {"action": "convert", "output": "pic.jpg"},
          "The image_edit tool needs a path to convert.",
        ),
        (
          {"action": "resize", "path": "pic.png"},
          "The image_edit tool needs an output to resize.",
        ),
        (
          {"action": "montage", "output": "grid.png"},
          "The image_edit tool needs inputs to montage.",
        ),
        (
          {"action": "composite", "path": "pic.png", "output": "both.png"},
          "The image_edit tool needs overlay to composite.",
        ),
      ];
      for (final (args, message) in cases) {
        final client = clientCalling(imageToolName, args);
        final t = agentTurn(client);
        final events = await runTurn(t);
        final result = events.whereType<ToolResultEvent>().single.result;
        expect(result.returnCode, -1, reason: "$args");
        expect(result.exceptionInfo, contains(message), reason: "$args");
        expect(t.image.calls, isEmpty, reason: "$args");
      }
    });
  });

  group("the operations the tools call", () {
    test("every pdf action runs its operation", () async {
      final cases = <(Map<String, Object?>, String)>[
        ({"action": "info", "path": "doc.pdf"}, PdfOp.info.op),
        ({"action": "extract_text", "path": "doc.pdf"}, PdfOp.extractText.op),
        (
          {"action": "render", "path": "doc.pdf", "out_dir": "pages"},
          PdfOp.render.op,
        ),
        (
          {
            "action": "merge",
            "inputs": ["a.pdf", "b.pdf"],
            "output": "all.pdf",
          },
          PdfOp.merge.op,
        ),
        (
          {"action": "split", "path": "doc.pdf", "out_dir": "pages"},
          PdfOp.split.op,
        ),
        (
          {
            "action": "fill_form",
            "path": "doc.pdf",
            "fields": {"name": "Ada"},
            "output": "filled.pdf",
          },
          PdfOp.fillForm.op,
        ),
        (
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
          PdfOp.create.op,
        ),
      ];
      for (final (args, op) in cases) {
        final client = clientCalling(pdfToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.pdf.calls.single.$1, op, reason: "$args");
      }
    });

    test("the shim receives the paths resolved", () async {
      final client = clientCalling(pdfToolName, {
        "action": "merge",
        "inputs": ["a.pdf", "b.pdf"],
        "output": "all.pdf",
      });
      final t = agentTurn(client);
      await single(t);
      final args = t.pdf.calls.single.$2;
      expect(args["inputs"], [t.path("a.pdf"), t.path("b.pdf")]);
      expect(args["output"], t.path("all.pdf"));
    });

    test("extract_text answers the pages' text itself", () async {
      final client = clientCalling(pdfToolName, {
        "action": "extract_text",
        "path": "doc.pdf",
      });
      final t = agentTurn(client);
      t.pdf.outcome = const MediaOutcome.ok({"text": "Hello pages"});
      final result = await single(t);
      expect(result.returnCode, 0);
      expect(result.output, "Hello pages");
    });

    test("every media action runs its operation", () async {
      final cases = <(Map<String, Object?>, String)>[
        ({"action": "probe", "path": "clip.mp4"}, MediaOp.probe.op),
        (
          {
            "action": "convert",
            "path": "clip.mp4",
            "output": "out.webm",
            "crf": 28,
          },
          MediaOp.convert.op,
        ),
        (
          {"action": "extract_audio", "path": "clip.mp4", "output": "out.wav"},
          MediaOp.extractAudio.op,
        ),
        (
          {
            "action": "thumbnail",
            "path": "clip.mp4",
            "output": "thumb.png",
            "time": 2,
          },
          MediaOp.thumbnail.op,
        ),
        (
          {
            "action": "concat",
            "inputs": ["a.mp4", "b.mp4"],
            "output": "all.mp4",
          },
          MediaOp.concat.op,
        ),
      ];
      for (final (args, op) in cases) {
        final client = clientCalling(mediaToolName, args);
        final t = agentTurn(
          client,
          session: sessionOpening(const MediaScope()),
        );
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.media.calls.single.$1, op, reason: "$args");
      }
    });

    test("convert passes the options through and resolves the paths", () async {
      final client = clientCalling(mediaToolName, {
        "action": "convert",
        "path": "clip.mp4",
        "output": "out.webm",
        "crf": 28,
      });
      final t = agentTurn(client, session: sessionOpening(const MediaScope()));
      await single(t);
      final args = t.media.calls.single.$2;
      expect(args["path"], t.path("clip.mp4"));
      expect(args["output"], t.path("out.webm"));
      expect(args["crf"], 28);
    });

    test("every image action runs its operation", () async {
      final cases = <(Map<String, Object?>, String)>[
        ({"action": "identify", "path": "pic.png"}, ImageOp.identify.op),
        (
          {"action": "convert", "path": "pic.png", "output": "pic.jpg"},
          ImageOp.convert.op,
        ),
        (
          {
            "action": "resize",
            "path": "pic.png",
            "output": "small.png",
            "width": 16,
          },
          ImageOp.resize.op,
        ),
        (
          {
            "action": "crop",
            "path": "pic.png",
            "output": "cut.png",
            "width": 8,
            "height": 8,
          },
          ImageOp.crop.op,
        ),
        (
          {"action": "rotate", "path": "pic.png", "output": "turned.png"},
          ImageOp.rotate.op,
        ),
        (
          {
            "action": "composite",
            "path": "pic.png",
            "overlay": "mark.png",
            "output": "both.png",
          },
          ImageOp.composite.op,
        ),
        (
          {
            "action": "montage",
            "inputs": ["a.png", "b.png"],
            "output": "grid.png",
          },
          ImageOp.montage.op,
        ),
        (
          {"action": "strip", "path": "pic.png", "output": "clean.png"},
          ImageOp.strip.op,
        ),
      ];
      for (final (args, op) in cases) {
        final client = clientCalling(imageToolName, args);
        final t = agentTurn(client);
        final result = await single(t);
        expect(result.returnCode, 0, reason: "$args");
        expect(t.image.calls.single.$1, op, reason: "$args");
      }
    });

    test("a shim error becomes the call's failure", () async {
      final client = clientCalling(pdfToolName, {
        "action": "info",
        "path": "doc.pdf",
      });
      final t = agentTurn(client);
      t.pdf.outcome = const MediaOutcome.failed("cannot open the PDF");
      final result = await single(t);
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, "cannot open the PDF");
    });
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
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("Denied by a permission rule"));
      expect(result.decidedBy, PermissionSource.rule);
      expect(result.decided, PermissionDecision.deny);
      expect(t.media.calls, isEmpty);
    });

    test(
      "an allow rule lets a read run in ask mode without a banner",
      () async {
        final path = _outsidePath("clip.mp4");
        final client = clientCalling(mediaToolName, {
          "action": "probe",
          "path": path,
        });
        final t = agentTurn(
          client,
          session: sessionOpening(const MediaScope()),
          approveMode: ApproveMode.ask,
          policy: StandingPermissions(
            permissions: [
              PermissionRule(
                tool: mediaToolName,
                pattern: path,
                decision: PermissionDecision.allow,
              ),
            ],
          ),
        );
        t.write(path);
        final result = await single(t);
        expect(result.returnCode, 0);
        expect(t.media.calls.single.$1, MediaOp.probe.op);
        expect(t.asked, isEmpty);
      },
    );

    test("a deny rule naming the input does not stop a write, "
        "which is judged by its output", () async {
      final input = _outsidePath("doc.pdf");
      final outDir = _outsidePath("export");
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": input,
        "out_dir": outDir,
      });
      final t = agentTurn(
        client,
        policy: StandingPermissions(
          writableDirs: [p.dirname(input)],
          permissions: [
            PermissionRule(
              tool: pdfToolName,
              pattern: input,
              decision: PermissionDecision.deny,
            ),
          ],
        ),
      );
      t.write(input);
      final result = await single(t);
      expect(result.returnCode, 0);
      expect(t.pdf.calls.single.$1, PdfOp.render.op);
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
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("Denied by a permission rule"));
      expect(t.pdf.calls, isEmpty);
    });

    test(
      "an unruled write outside the workspaces raises the banner, naming the output",
      () async {
        final outDir = _outsidePath("export");
        final client = clientCalling(pdfToolName, {
          "action": "render",
          "path": "doc.pdf",
          "out_dir": outDir,
        });
        final t = agentTurn(client, approveMode: ApproveMode.ask);
        t.write(t.path("doc.pdf"));
        final result = await single(t);
        expect(result.returnCode, 0);
        expect(t.asked.single.argumentsText, outDir);
        expect(t.pdf.calls.single.$1, PdfOp.render.op);
      },
    );

    test("denying the banner refuses the call and runs nothing", () async {
      final outDir = _outsidePath("export");
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": outDir,
      });
      final t = agentTurn(
        client,
        approveMode: ApproveMode.ask,
        answer: ApprovalResponse.deny,
      );
      t.write(t.path("doc.pdf"));
      final result = await single(t);
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("The user denied this command"));
      expect(t.pdf.calls, isEmpty);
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
          expect(result.returnCode, -1, reason: tool);
          expect(result.exceptionInfo, contains("outside the workspaces"));
          final port = switch (tool) {
            pdfToolName => t.pdf,
            mediaToolName => t.media,
            _ => t.image,
          };
          expect(port.calls, isEmpty, reason: tool);
          expect(t.asked, isEmpty, reason: tool);
        }
      },
    );

    test("a granted folder lets the call read its file", () async {
      final outside = _outsidePath("outside.pdf");
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": outside,
        "out_dir": "pages",
      });
      final t = agentTurn(
        client,
        policy: StandingPermissions(writableDirs: [p.dirname(outside)]),
      );
      t.write(outside);
      final result = await single(t);
      expect(result.returnCode, 0);
      expect(t.pdf.calls.single.$1, PdfOp.render.op);
    });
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
      final files = [
        t.write(t.path("pages/page-1.png")),
        t.write(t.path("pages/page-2.jpg")),
        t.write(t.path("pages/notes.txt")),
        t.path("pages/missing.png"),
        t.write(t.path("pages/page-5.png")),
      ];
      t.pdf.outcome = MediaOutcome.ok({"files": files});
      final events = await runTurn(t);
      final images = events.whereType<ImageEvent>().toList();
      expect(images.map((e) => e.part.filename), ["page-1.png", "page-2.jpg"]);
      expect(t.saved.map((e) => e.$1), ["page-1.png", "page-2.jpg"]);
      expect(images.first.part.resource, "res-page-1.png");
      expect(events.whereType<ToolResultEvent>().single.result.returnCode, 0);
    });

    test("a model that does not see images is shown none", () async {
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": "pages",
      });
      final t = agentTurn(client, seesImages: false);
      t.write(t.path("doc.pdf"));
      t.pdf.outcome = MediaOutcome.ok({
        "files": [t.write(t.path("pages/page-1.png"))],
      });
      final events = await runTurn(t);
      expect(events.whereType<ImageEvent>(), isEmpty);
    });

    test("a turn with nowhere to save resources is shown none", () async {
      final client = clientCalling(pdfToolName, {
        "action": "render",
        "path": "doc.pdf",
        "out_dir": "pages",
      });
      final t = agentTurn(client, savesResources: false);
      t.write(t.path("doc.pdf"));
      t.pdf.outcome = MediaOutcome.ok({
        "files": [t.write(t.path("pages/page-1.png"))],
      });
      final events = await runTurn(t);
      expect(events.whereType<ImageEvent>(), isEmpty);
    });

    test("a thumbnail and an edited image attach the same way", () async {
      final thumb = clientCalling(mediaToolName, {
        "action": "thumbnail",
        "path": "clip.mp4",
        "output": "thumb.png",
      });
      final t = agentTurn(thumb, session: sessionOpening(const MediaScope()));
      t.media.outcome = MediaOutcome.ok({
        "files": [t.write(t.path("thumb.png"))],
      });
      final thumbEvents = await runTurn(t);
      expect(thumbEvents.whereType<ImageEvent>().map((e) => e.part.filename), [
        "thumb.png",
      ]);

      final edited = clientCalling(imageToolName, {
        "action": "resize",
        "path": "pic.png",
        "output": "small.png",
      });
      final t2 = agentTurn(edited);
      t2.image.outcome = MediaOutcome.ok({
        "files": [t2.write(t2.path("small.png"))],
      });
      final editEvents = await runTurn(t2);
      expect(editEvents.whereType<ImageEvent>().map((e) => e.part.filename), [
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
      t.media.outcome = const MediaOutcome.stopped();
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
      t.pdf.onCall = (_, _) => pending.future;
      t.pdf.onCancel = () => cancelled = true;
      final events = <AgentEvent>[];
      final done = t.agent.run(userMessage("go")).forEach(events.add);
      await waitFor(() => t.pdf.calls.isNotEmpty, what: "the call to start");
      await t.agent.cancel();
      await done;
      expect(cancelled, isTrue);
      expect(t.pdf.calls.single.$1, PdfOp.info.op);
      expect(events.last, isA<DoneEvent>());
    });
  });
}
