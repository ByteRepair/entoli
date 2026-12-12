import "dart:io";

import "package:entoli_core/model/confined_workspace.dart";
import "package:entoli_core/model/sync/workspace_call.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late String root;
  late Directory outside;
  late ConfinedWorkspace workspace;

  setUp(() {
    final config = tempConfig();
    root = config.projectWorkspaceDir();
    outside = Directory("${config.dataDir}/outside")..createSync();
    File("${outside.path}/secret.txt").writeAsStringSync("secret");
    workspace = ConfinedWorkspace(
      const LocalFileSystem(),
      root,
      maxFileBytes: 8,
    );
  });

  final refused = throwsA(isA<FileSystemException>());

  test("what it lists, makes and renames is named from its own root", () async {
    Directory("$root/src").createSync();
    expect(await workspace.createFile("/src", "a.txt"), "/src/a.txt");
    expect(await workspace.rename("/src/a.txt", "b.txt"), "/src/b.txt");
    await workspace.writeText("/src/b.txt", "text");

    expect((await workspace.list("/")).map((e) => e.path), ["/src"]);
    expect((await workspace.list("/src")).map((e) => e.path), ["/src/b.txt"]);
    expect(await workspace.readText("/src/b.txt"), "text");
    await workspace.deleteEntries(["/src"]);
    expect(await workspace.list("/"), isEmpty);
  });

  test("nothing above the folder is reached, and the folder stays", () async {
    const up = "/../../../outside/secret.txt";
    await expectLater(() => workspace.readTextHead(up), refused);
    await expectLater(() => workspace.writeText(up, "x"), refused);
    await expectLater(() => workspace.deleteEntries([up]), refused);
    await expectLater(() => workspace.deleteEntries(["/"]), refused);
    expect(Directory(root).existsSync(), isTrue);
  });

  test("a link is neither listed nor followed", () async {
    Link("$root/way-out").createSync(outside.path);

    expect(await workspace.list("/"), isEmpty);
    await expectLater(() => workspace.list("/way-out"), refused);
    await expectLater(
      () => workspace.readTextHead("/way-out/secret.txt"),
      refused,
    );
    await expectLater(() => workspace.createFile("/", "way-out/new"), refused);
    expect(outside.listSync(), hasLength(1));
  }, skip: Platform.isWindows);

  test("a file over the limit is neither read whole nor written", () async {
    File("$root/big.txt").writeAsStringSync("123456789");
    await expectLater(() => workspace.readText("/big.txt"), refused);
    await expectLater(
      () => workspace.writeText("/a.txt", "123456789"),
      refused,
    );
    expect(File("$root/a.txt").existsSync(), isFalse);
  });

  test("a write's text is asked for only where it may be written", () async {
    var asked = 0;
    Future<void> write(String path, int bytes) =>
        WorkspaceCall.write(path, bytes).on(
          workspace,
          text: (_) async {
            asked++;
            return "text";
          },
        );

    await expectLater(() => write("/a.txt", 9), refused);
    await expectLater(() => write("/../../../outside/a.txt", 4), refused);
    expect(asked, 0);

    await write("/a.txt", 4);
    expect(asked, 1);
    expect(File("$root/a.txt").readAsStringSync(), "text");
  });
}
