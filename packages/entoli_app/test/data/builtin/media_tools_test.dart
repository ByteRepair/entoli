import "dart:async";
import "dart:io";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/media_tool.dart";
import "package:entoli_core/agent/tools/pdf_tool.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/media_tools.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "../../harness.dart" show waitFor;
import "builtin_fakes.dart";

const _pdf = pdfToolName, _media = mediaToolName, _image = imageToolName;
const _takes = 'takes {"action": one of';
const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0];

/// One call recorded by [_FakePort].
class _FakeCall implements MediaCall {
  _FakeCall(this._outcome, this._onCancel);

  final Future<MediaOutcome> _outcome;
  final void Function() _onCancel;

  @override
  Future<MediaOutcome> get outcome => _outcome;

  @override
  void cancel() => _onCancel();
}

/// The one port all three tools run through, recording what was asked.
class _FakePort implements MediaPorts {
  final calls = <(String, Map<String, Object?>)>[];
  final stagingRoots = <String?>[];
  MediaOutcome outcome = const MediaOutcome.ok(<String, Object?>{});
  Future<MediaOutcome> Function(String, Map<String, Object?>)? onCall;
  int cancels = 0;

  @override
  MediaCall call(String op, Map<String, Object?> args, {String? stagingRoot}) {
    calls.add((op, Map.of(args)));
    stagingRoots.add(stagingRoot);
    return _FakeCall(
      onCall?.call(op, args) ?? Future.value(outcome),
      () => cancels++,
    );
  }

  @override
  void close() {}
}

typedef _T = ({BuiltinAgent agent, String workspace, _FakePort port});

String _path(_T t, String name) => p.join(t.workspace, name);

String _write(_T t, String name, [List<int> bytes = const [1, 2, 3]]) {
  final path = _path(t, name);
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  return path;
}

String _outside([String name = "outside"]) {
  final dir = Directory.systemTemp.createTempSync("agent-media-outside");
  addTearDown(() => dir.deleteSync(recursive: true));
  return p.join(dir.path, name);
}

Map<String, Object?> _args(String? a, Map<String, Object?> e) => {
  "action": ?a,
  ...e,
};

void main() {
  _T build(
    FakeLlmClient client, {
    BuiltinSession? session,
    bool port = true,
    bool media = true,
    bool sees = true,
    bool saves = true,
    bool attachments = false,
    bool seesPdfs = true,
    PromptLibrary? library,
    StandingPermissions policy = const StandingPermissions(),
  }) {
    final root = Directory.systemTemp.createTempSync("agent-media-test");
    addTearDown(() => root.deleteSync(recursive: true));
    final workspace = p.join(root.path, "chats", "chat-1");
    final project = p.join(root.path, "project");
    Directory(workspace).createSync(recursive: true);
    Directory(project).createSync(recursive: true);
    final resources = p.join(workspace, "resources");
    if (attachments) Directory(resources).createSync(recursive: true);
    final fake = _FakePort();
    final agent = BuiltinAgent(
      fs: const LocalFileSystem(),
      session: session ?? sessionOpening(const DocumentsScope()),
      client: client,
      shell: FakeShell((_) => ok(""), canRunCommands: true),
      workspace: workspace,
      projectWorkspace: project,
      model: "fake-model",
      approveMode: ApproveMode.never,
      approve: (_) async => ApprovalResponse.allow,
      answer: (request) => Future.value(request.unanswered),
      caps: AgentCapabilities.forTurn(
        commands: true,
        disabled: const {},
        media: media,
      ),
      mediaTools: port ? fake : null,
      seesImages: sees,
      seesPdfs: seesPdfs,
      attachmentsDir: attachments ? resources : null,
      library: library,
      policy: () async => policy,
      saveResource: saves ? (_, _) async => "res" : null,
    );
    return (agent: agent, workspace: workspace, port: fake);
  }

  Future<List<AgentEvent>> run(_T t) => t.agent.run(userMessage("go")).toList();

  _T scripted(
    String tool,
    String? action,
    Map<String, Object?> extra, {
    bool sees = true,
    bool saves = true,
    bool attachments = false,
    StandingPermissions policy = const StandingPermissions(),
  }) => build(
    FakeLlmClient([
      [fileCall(tool, _args(action, extra))],
      [saidOnly("done")],
    ]),
    session: sessionOpening(
      tool == _media ? const MediaScope() : const DocumentsScope(),
    ),
    sees: sees,
    saves: saves,
    attachments: attachments,
    policy: policy,
  );

  Future<(_T, ToolResult)> call(
    String tool,
    String? action,
    Map<String, Object?> extra, {
    MediaOutcome? outcome,
    StandingPermissions policy = const StandingPermissions(),
  }) async {
    final t = scripted(tool, action, extra, policy: policy);
    if (outcome != null) t.port.outcome = outcome;
    final events = await run(t);
    return (t, events.whereType<ToolResultEvent>().single.result);
  }

  test("tools ride their skill and the media port", () async {
    Future<Set<String>> names({
      BuiltinSession? session,
      bool port = true,
      bool media = true,
    }) async {
      final client = FakeLlmClient([
        [saidOnly("done")],
      ]);
      await run(build(client, session: session, port: port, media: media));
      return {for (final tool in client.calls.first.tools) tool.name};
    }

    expect(await names(), containsAll([_pdf, _image]));
    expect(await names(), isNot(contains(_media)));
    final media = await names(session: sessionOpening(const MediaScope()));
    expect(media, contains(_media));
    expect(media, isNot(contains(_pdf)));
    expect(await names(session: BuiltinSession()), isNot(contains(_pdf)));
    expect(await names(port: false), isNot(contains(_pdf)));
    expect(await names(media: false), isNot(contains(_pdf)));
  });

  test("unknown actions and missing arguments are refused", () async {
    final bad = <(String, String?, Map<String, Object?>, String)>[
      (_pdf, "explode", {"path": "a"}, ""),
      (_pdf, null, {"path": "a"}, ""),
      (_pdf, "info", const {}, "needs a path"),
      (_pdf, "render", {"path": "a"}, "path and out_dir to render"),
      (
        _pdf,
        "merge",
        {
          "inputs": ["a"],
        },
        "two or more PDFs",
      ),
      (_media, "explode", const {}, ""),
      (_media, null, const {}, ""),
      (_media, "probe", const {}, "needs a path to probe"),
      (_media, "convert", {"path": "v"}, "path and output to convert"),
      (_image, "explode", const {}, ""),
      (_image, null, {"path": "i"}, ""),
      (_image, "identify", const {}, "needs a path to identify"),
      (_image, "convert", {"path": "i"}, "needs an output to convert"),
      (_image, "rotate", {"path": "i", "output": "o"}, "degrees"),
    ];
    for (final (tool, action, extra, message) in bad) {
      final (t, result) = await call(tool, action, extra);
      final why = "$tool $action $extra";
      expect(result.returnCode, -1, reason: why);
      expect(
        result.exceptionInfo,
        contains(
          action == null || action == "explode"
              ? "The $tool tool $_takes"
              : message,
        ),
        reason: why,
      );
      expect(t.port.calls, isEmpty, reason: why);
    }
  });

  test("actions map to ops and forward arguments", () async {
    final cases = <(String, String, Map<String, Object?>)>[
      (_pdf, "info", {"path": "a"}),
      (_pdf, "extract_text", {"path": "a"}),
      (_pdf, "render", {"path": "a", "out_dir": "d", "dpi": 200, "pages": "1"}),
      (
        _pdf,
        "merge",
        {
          "inputs": ["a", "b"],
          "output": "o",
        },
      ),
      (_media, "probe", {"path": "v"}),
      (_media, "convert", {"path": "v", "output": "o", "crf": 28}),
      (_media, "thumbnail", {"path": "v", "output": "t", "time": 2}),
      (_image, "identify", {"path": "i"}),
      (_image, "convert", {"path": "i", "output": "o"}),
      (_image, "resize", {"path": "i", "output": "o", "fit": "fill"}),
      (_image, "crop", {"path": "i", "output": "o", "width": 8}),
      (_image, "rotate", {"path": "i", "output": "o", "degrees": 90}),
    ];
    for (final (tool, action, extra) in cases) {
      final (t, result) = await call(tool, action, extra);
      final why = "$tool $action";
      expect(result.returnCode, 0, reason: why);
      expect(t.port.calls.single.$1, _opFor(tool, action), reason: why);
      final sent = t.port.calls.single.$2;
      for (final MapEntry(:key, :value) in extra.entries) {
        final actual = sent[key];
        switch (key) {
          case "path":
            expect(actual, _path(t, value as String), reason: "$why $key");
          case "inputs":
            expect(actual, [
              for (final f in value as List<String>) _path(t, f),
            ], reason: "$why $key");
          case "output":
            expect(actual, _path(t, value as String), reason: "$why $key");
          case "out_dir":
            expect(actual, _path(t, value as String), reason: "$why $key");
          default:
            expect(actual, value, reason: "$why $key");
        }
      }
      final read =
          action == "info" ||
          action == "extract_text" ||
          action == "probe" ||
          action == "identify";
      expect(
        t.port.stagingRoots.single,
        read ? isNull : p.join(t.workspace, ".entoli-tmp"),
        reason: "$why staging root",
      );
    }
  });

  test("extract_text wording and shim failure", () async {
    final (_, text) = await call(_pdf, "extract_text", {
      "path": "a",
    }, outcome: const MediaOutcome.ok({"text": "Hello pages"}));
    expect(text.output, "Hello pages");
    final (_, failed) = await call(_pdf, "info", {
      "path": "a",
    }, outcome: const MediaOutcome.failed("cannot open the PDF"));
    expect(failed.returnCode, -1);
    expect(failed.exceptionInfo, "cannot open the PDF");
  });

  test("stopping cancels the port call and says Stopped.", () async {
    final t = scripted(_pdf, "info", {"path": "a"});
    _write(t, "a");
    final pending = Completer<MediaOutcome>();
    t.port.onCall = (_, _) => pending.future;
    final events = <AgentEvent>[];
    final done = t.agent.run(userMessage("go")).forEach(events.add);
    await waitFor(() => t.port.calls.isNotEmpty, what: "the call to start");
    await t.agent.cancel();
    await done;
    expect(t.port.cancels, 1);
    final result = events.whereType<ToolResultEvent>().single.result;
    expect(result.returnCode, -1);
    expect(result.exceptionInfo, "Stopped.");
    expect(events.last, isA<DoneEvent>());
  });

  test(
    "stopping a write cancels the port call and names a staging root",
    () async {
      final t = scripted(_media, "convert", {"path": "v", "output": "out.mp4"});
      _write(t, "v");
      final pending = Completer<MediaOutcome>();
      t.port.onCall = (_, args) async {
        expect(args["output"], _path(t, "out.mp4"));
        return pending.future;
      };
      final events = <AgentEvent>[];
      final done = t.agent.run(userMessage("go")).forEach(events.add);
      await waitFor(() => t.port.calls.isNotEmpty, what: "the call to start");
      await t.agent.cancel();
      await done;
      expect(t.port.cancels, 1);
      expect(t.port.stagingRoots, [p.join(t.workspace, ".entoli-tmp")]);
      final result = events.whereType<ToolResultEvent>().single.result;
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, "Stopped.");
      pending.complete(const MediaOutcome.failed("Stopped."));
    },
  );

  test("outside paths refused, grants allowed, outputs gated", () async {
    for (final (tool, action, extra)
        in <(String, String, Map<String, Object?>)>[
          (_pdf, "render", {"out_dir": "d"}),
          (_media, "convert", {"output": "o"}),
          (_image, "resize", {"output": "o"}),
        ]) {
      final (t, result) = await call(tool, action, {
        ...extra,
        "path": _outside(),
      });
      expect(result.exceptionInfo, contains("outside the workspaces"));
      expect(t.port.calls, isEmpty, reason: tool);
    }

    final path = _outside("v");
    final (grantedTurn, granted) = await call(_media, "convert", {
      "path": path,
      "output": "o",
    }, policy: StandingPermissions(writableDirs: [p.dirname(path)]));
    expect(granted.returnCode, 0);
    expect(grantedTurn.port.calls.single.$2["path"], path);

    final out = _outside("o");
    final (deniedTurn, denied) = await call(
      _media,
      "convert",
      {"path": "v", "output": out},
      policy: StandingPermissions(
        permissions: [
          PermissionRule(
            tool: _media,
            pattern: out,
            decision: PermissionDecision.deny,
          ),
        ],
      ),
    );
    expect(denied.exceptionInfo, contains("Denied by a permission rule"));
    expect(denied.decidedBy, PermissionSource.rule);
    expect(deniedTurn.port.calls, isEmpty);
  });

  Future<List<String>> attached(List<(String, List<int>?)> files) async {
    final t = scripted(_pdf, "render", {"path": "a", "out_dir": "d"});
    _write(t, "a");
    t.port.outcome = MediaOutcome.ok({
      "files": [
        for (final (name, bytes) in files)
          if (bytes == null)
            _path(t, "d/$name")
          else
            _write(t, "d/$name", bytes),
      ],
    });
    final events = await run(t);
    return [for (final e in events.whereType<ImageEvent>()) e.part.filename];
  }

  test("render attaches four images and skips unreadable", () async {
    expect(await attached([for (var i = 1; i <= 5; i++) ("p$i.png", _png)]), [
      "p1.png",
      "p2.png",
      "p3.png",
      "p4.png",
    ]);
    expect(
      await attached([
        ("p1.png", _png),
        ("notes.txt", "notes".codeUnits),
        ("missing.png", null),
        ("p2.jpg", _jpeg),
        ("p5.png", _png),
      ]),
      ["p1.png", "p2.jpg"],
    );
  });

  test("attachments honour seesImages and savesResources", () async {
    for (final options in [
      (sees: false, saves: true),
      (sees: true, saves: false),
    ]) {
      final t = scripted(
        _pdf,
        "render",
        {"path": "a", "out_dir": "d"},
        sees: options.sees,
        saves: options.saves,
      );
      _write(t, "a");
      t.port.outcome = MediaOutcome.ok({
        "files": [_write(t, "d/p1.png", _png)],
      });
      final events = await run(t);
      expect(events.whereType<ImageEvent>(), isEmpty, reason: "$options");
    }

    for (final (tool, action, extra)
        in <(String, String, Map<String, Object?>)>[
          (_media, "thumbnail", {"path": "v", "output": "t"}),
          (_image, "rotate", {"path": "i", "output": "o", "degrees": 90}),
        ]) {
      final t = scripted(tool, action, extra);
      t.port.outcome = MediaOutcome.ok({
        "files": [_write(t, "a.png", _png), _write(t, "b.png", _png)],
      });
      final events = await run(t);
      expect(
        [for (final e in events.whereType<ImageEvent>()) e.part.filename],
        ["a.png"],
        reason: tool,
      );
    }
  });

  test("a PDF read points at its skill before the tool", () async {
    final library = PromptLibrary([skillDoc("documents")]);
    const pdfBytes = [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34];

    final closed = build(
      FakeLlmClient([
        [readCall("spec.pdf")],
        [saidOnly("done")],
      ]),
      session: BuiltinSession(),
      seesPdfs: false,
      library: library,
    );
    _write(closed, "spec.pdf", pdfBytes);
    final closedEvents = await run(closed);
    expect(
      closedEvents.whereType<ToolResultEvent>().single.result.output,
      contains("Load the `documents` skill"),
    );

    final open = build(
      FakeLlmClient([
        [readCall("spec.pdf")],
        [saidOnly("done")],
      ]),
      seesPdfs: false,
      library: library,
    );
    _write(open, "spec.pdf", pdfBytes);
    final openEvents = await run(open);
    expect(
      openEvents.whereType<ToolResultEvent>().single.result.output,
      contains("`pdf` tool"),
    );
  });

  test("media writes refuse the chat's attachments", () async {
    final t = scripted(_image, "convert", {
      "path": "a",
      "output": "resources/out.png",
    }, attachments: true);
    _write(t, "a");
    final events = await run(t);
    final result = events.whereType<ToolResultEvent>().single.result;
    expect(result.returnCode, -1);
    expect(result.exceptionInfo, contains("attachments are read-only"));
    expect(t.port.calls, isEmpty);

    final read = scripted(_image, "identify", {
      "path": "resources/shot.png",
    }, attachments: true);
    _write(read, "resources/shot.png", _png);
    final readEvents = await run(read);
    expect(readEvents.whereType<ToolResultEvent>().single.result.returnCode, 0);
    expect(read.port.calls, hasLength(1));
  });
}

String _opFor(String tool, String action) => switch (tool) {
  _pdf => PdfOp.values.firstWhere((o) => o.action == action).op,
  _media => MediaOp.values.firstWhere((o) => o.action == action).op,
  _ => ImageOp.values.byName(action).op,
};
