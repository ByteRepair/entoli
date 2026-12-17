import "dart:io";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "../../harness.dart";
import "builtin_fakes.dart";

/// External Files over directories on this machine: a folder's ref is its
/// path, and one in [lost] no longer opens.
class _Disk extends ExternalFilesIntegration {
  _Disk(
    Map<String, Directory> folders, {
    this.lost = const {},
    this.sized = true,
  }) {
    settings.set(ExternalFilesIntegration.folders, [
      for (final MapEntry(key: name, value: dir) in folders.entries)
        PickedFolder(name: name, ref: dir.path),
    ]);
  }

  final Set<String> lost;

  /// Whether a listing says how large a file is, which a provider may not
  /// know before it downloads one.
  final bool sized;

  String _local(ExternalPath path) =>
      p.joinAll([path.folder.ref, ...path.inside]);

  @override
  Future<PickedFolder?> pickFolder() async => null;

  @override
  Future<bool> opens(PickedFolder folder) async => !lost.contains(folder.name);

  @override
  Future<List<ExternalEntry>> list(ExternalPath folder) async {
    final dir = Directory(_local(folder));
    if (!dir.existsSync()) throw NothingAt(folder);
    return [
      for (final entity in dir.listSync())
        ExternalEntry(
          name: p.basename(entity.path),
          directory: entity is Directory,
          size: entity is File && sized ? entity.lengthSync() : null,
        ),
    ];
  }

  @override
  Future<void> copyOut(ExternalPath from, String localPath) async {
    File(_local(from)).copySync(localPath);
  }

  @override
  Future<void> copyIn(String localPath, ExternalPath to) async {
    final target = File(_local(to));
    target.parent.createSync(recursive: true);
    File(localPath).copySync(target.path);
  }
}

/// A shared folder holding notes and a photo, and the chat's workspace.
class _World {
  _World({Set<String> lost = const {}, bool sized = true}) {
    File(p.join(notes.path, "todo.md")).writeAsStringSync("- buy milk\n");
    Directory(p.join(notes.path, "Trips")).createSync();
    File(p.join(notes.path, "Trips", "rome.md")).writeAsStringSync("Rome");
    File(p.join(notes.path, "photo.jpg")).writeAsBytesSync([0xff, 0xd8, 0xc3]);
    disk = _Disk({"Notes": notes, "Old": tempDir()}, lost: lost, sized: sized);
  }

  final notes = tempDir();
  final workspace = tempDir();
  late final _Disk disk;

  /// The results of [calls], made in one turn, each approved or refused as
  /// [approve] says.
  Future<List<ToolResult>> run(
    List<(String, Map<String, Object?>)> calls, {
    bool approve = true,
  }) async {
    final events = await BuiltinAgent(
      fs: const LocalFileSystem(),
      session: sessionOpening(IntegrationScope(externalFilesKind.skill!)),
      client: FakeLlmClient([
        for (final (i, (tool, arguments)) in calls.indexed)
          [fileCall(tool, arguments, id: "c$i")],
        [saidOnly("done")],
      ]),
      shell: FakeShell((_) => ok("")),
      workspace: workspace.path,
      projectWorkspace: workspace.path,
      model: "fake-model",
      options: const BuiltinOptions(),
      approveMode: ApproveMode.ask,
      approve: (_) async =>
          approve ? ApprovalResponse.allow : ApprovalResponse.deny,
      answer: (request) async => request.unanswered,
      integrations: [disk],
    ).run(userMessage("go")).toList();
    return [
      for (final event in events.whereType<ToolResultEvent>()) event.result,
    ];
  }
}

/// What the model reads of [result]: a failure's reason, or the answer.
String said(ToolResult result) => result.exceptionInfo ?? result.output;

void main() {
  test(
    "the agent sees the shared folders that open, and nothing else",
    () async {
      final world = _World(lost: {"Old"});
      final [shared, inside, lost, escaping] = await world.run([
        ("external_files_list", {}),
        ("external_files_list", {"path": "Notes"}),
        ("external_files_read", {"path": "Old/anything.md"}),
        ("external_files_read", {"path": "Notes/../secret"}),
      ]);
      expect(shared.output, '[{"name":"Notes","kind":"folder"}]');
      expect(inside.output, startsWith('[{"name":"Trips","kind":"folder"}'));
      expect(said(lost), contains("No folder is named Old"));
      expect(said(escaping), contains("no `.` or `..`"));
    },
  );

  test("reading takes text, and sends anything else to be fetched", () async {
    final world = _World();
    final [text, photo, folder] = await world.run([
      ("external_files_read", {"path": "Notes/todo.md"}),
      ("external_files_read", {"path": "Notes/photo.jpg"}),
      ("external_files_read", {"path": "Notes/Trips"}),
    ]);
    expect(text.output, "- buy milk\n");
    expect(said(photo), contains("not text: `external_files_fetch`"));
    expect(said(folder), contains("is a folder"));
  });

  test("a file too large to read is refused, its size known or not", () async {
    final world = _World(sized: false);
    File(
      p.join(world.notes.path, "log.txt"),
    ).writeAsStringSync("x" * (300 * 1024));
    final [log] = await world.run([
      ("external_files_read", {"path": "Notes/log.txt"}),
    ]);
    expect(said(log), contains("larger than 256 KB"));
  });

  test("search finds names under every shared folder", () async {
    final world = _World();
    final [found] = await world.run([
      ("external_files_search", {"query": "ROME"}),
    ]);
    expect(found.output, "Notes/Trips/rome.md");
  });

  test(
    "a file is fetched into the workspace and put back, never from outside it",
    () async {
      final world = _World();
      File(p.join(world.workspace.path, "plan.md")).writeAsStringSync("Plan");
      final elsewhere = tempDir();
      final outside = File(p.join(elsewhere.path, "secret.txt"))
        ..writeAsStringSync("secret");
      Link(p.join(world.workspace.path, "away")).createSync(elsewhere.path);
      Directory(p.join(world.workspace.path, "docs")).createSync();
      File(
        p.join(world.workspace.path, "docs", "keep.md"),
      ).writeAsStringSync("");
      final [fetched, intoFolder, linked, put, refused] = await world.run([
        ("external_files_fetch", {"path": "Notes/photo.jpg", "to": "in/p.jpg"}),
        ("external_files_fetch", {"path": "Notes/todo.md", "to": "docs"}),
        ("external_files_fetch", {"path": "Notes/todo.md", "to": "away/t.md"}),
        (
          "external_files_put",
          {"from": "plan.md", "path": "Notes/New/plan.md"},
        ),
        ("external_files_put", {"from": outside.path, "path": "Notes/s.txt"}),
      ]);
      expect(fetched.returnCode, 0, reason: said(fetched));
      expect(
        File(p.join(world.workspace.path, "in", "p.jpg")).readAsBytesSync(),
        [0xff, 0xd8, 0xc3],
      );
      expect(intoFolder.returnCode, 0, reason: said(intoFolder));
      expect(
        Directory(p.join(world.workspace.path, "docs")).listSync().length,
        2,
        reason: "the file lands beside what the folder held",
      );
      expect(said(linked), contains("outside the workspace"));
      expect(File(p.join(elsewhere.path, "t.md")).existsSync(), isFalse);
      expect(put.returnCode, 0, reason: said(put));
      expect(
        File(p.join(world.notes.path, "New", "plan.md")).readAsStringSync(),
        "Plan",
      );
      expect(said(refused), contains("outside the workspace"));
      expect(File(p.join(world.notes.path, "s.txt")).existsSync(), isFalse);
    },
  );

  test("a write waits for the user's approval", () async {
    final world = _World();
    final write = (
      "external_files_write",
      {"path": "Notes/todo.md", "content": "  done\n"},
    );
    await world.run([write], approve: false);
    expect(
      File(p.join(world.notes.path, "todo.md")).readAsStringSync(),
      "- buy milk\n",
    );

    await world.run([write]);
    expect(
      File(p.join(world.notes.path, "todo.md")).readAsStringSync(),
      "  done\n",
      reason: "the content is written as given",
    );
  });
}
