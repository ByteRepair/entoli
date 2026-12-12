import "dart:async";
import "dart:io";

import "package:file/local.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:re_editor/re_editor.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/workspace.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";
import "package:entoli_core/transcript/storage.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../fakes.dart";
import "../harness.dart";

/// Another device's, which lists a folder once [answer] is called.
class _SlowWorkspace extends GuardedWorkspace {
  _SlowWorkspace()
    : super(const LocalWorkspace(LocalFileSystem()), <T>(write) => write());

  var _answer = Completer<void>();

  void answer() {
    _answer.complete();
    _answer = Completer();
  }

  @override
  bool get isOnDevice => false;

  @override
  Future<List<WorkspaceEntry>> list(String dir) async {
    await _answer.future;
    return super.list(dir);
  }
}

void main() {
  late TestApp app;
  late String root;

  void start({FakeFileHandoff? handoff}) {
    app = TestApp.create(handoff: handoff);
    root = app.config.projectWorkspaceDir();
    Directory(root).createSync(recursive: true);
  }

  tearDown(() => app.dispose());

  void seed({List<String> files = const [], List<String> folders = const []}) {
    for (final folder in folders) {
      Directory("$root/$folder").createSync(recursive: true);
    }
    for (final file in files) {
      File("$root/$file")
        ..createSync(recursive: true)
        ..writeAsStringSync("contents of $file");
    }
  }

  Future<void> open(WidgetTester tester) async {
    await app.pump(
      tester,
      WorkspacePage(
        workspace: app.container.read(workspaceProvider),
        root: root,
        title: "Chat workspace",
      ),
    );
    await settleIo(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settleIo(tester);
  }

  Future<void> menu(WidgetTester tester, String entry, String item) async {
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, entry),
        matching: find.byTooltip("More"),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets("another device's folder says it is being read", (tester) async {
    start();
    seed(files: ["src/main.dart"]);
    final slow = _SlowWorkspace();
    await app.pump(
      tester,
      WorkspacePage(workspace: slow, root: root, title: "Chat workspace"),
      settle: false,
    );
    slow.answer();
    await settleIo(tester);

    await tester.tap(find.text("src"));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    slow.answer();
    await settleIo(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text("main.dart"), findsOneWidget);
  });

  testWidgets("a file shows its size, a folder a chevron, folders first", (
    tester,
  ) async {
    start();
    seed(files: ["notes.txt"], folders: ["src"]);
    await open(tester);

    final titles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => (t.title as Text).data);
    expect(titles, ["src", "notes.txt"]);
    expect(find.text(formatSize("contents of notes.txt".length)), findsOne);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  testWidgets("an empty workspace says so", (tester) async {
    start();
    await open(tester);
    expect(find.text("Nothing here yet"), findsOneWidget);
  });

  testWidgets("a folder opens and closes in the tree, and leaves the main "
      "view alone", (tester) async {
    start();
    seed(files: ["src/main.dart", "notes.txt"], folders: ["src"]);
    await open(tester);

    await tap(tester, "notes.txt");
    expect(find.byType(TextFileView), findsOneWidget);
    await tester.tap(find.byType(BackButton).first);
    await settleIo(tester);

    await tester.tap(find.text("src"));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await settleIo(tester);
    expect(find.text("main.dart"), findsOneWidget);
    expect(find.byType(TextFileView), findsNothing);

    await tap(tester, "src");
    expect(find.text("main.dart"), findsNothing);
  });

  testWidgets("a second tap before the first read lands still opens the "
      "folder", (tester) async {
    start();
    seed(files: ["src/main.dart"], folders: ["src"]);
    await open(tester);

    await tester.tap(find.text("src"));
    await tester.tap(find.text("src"));
    await settleIo(tester);
    expect(find.text("main.dart"), findsOneWidget);
  });

  testWidgets("while selecting, a folder's chevron still opens it", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt", "src/b.txt"], folders: ["src"]);
    await open(tester);

    await tester.longPress(find.text("a.txt"));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.chevron_right));
    await settleIo(tester);
    expect(find.text("b.txt"), findsOneWidget);
    expect(find.text("1 selected"), findsOneWidget);
  });

  testWidgets("a text file opens in the main view, anything else is handed "
      "off", (tester) async {
    final handoff = FakeFileHandoff();
    start(handoff: handoff);
    seed(files: ["readme.md", "photo.png"]);
    await open(tester);

    await tap(tester, "photo.png");
    expect(handoff.opened, ["$root/photo.png"]);
    expect(find.byType(TextFileView), findsNothing);

    await tap(tester, "readme.md");
    expect(find.byType(TextFileView), findsOneWidget);
  });

  testWidgets("beside a docked sidebar the editor's menu is spread over its "
      "bar", (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    start();
    seed(files: ["a.txt"]);
    await open(tester);
    await tap(tester, "a.txt");

    expect(find.byTooltip("Copy"), findsOneWidget);
    expect(find.byTooltip("Text size"), findsOneWidget);
    expect(find.byTooltip("Open in another app"), findsOneWidget);
    expect(find.byTooltip("Wrap lines"), findsOneWidget);
  });

  testWidgets("on a phone the file is in front, and back returns to the tree", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt"]);
    await open(tester);

    await tap(tester, "a.txt");
    expect(find.byType(TextFileView), findsOneWidget);
    // The editor keeps its menu where there is no room to spread it.
    expect(find.byTooltip("Copy"), findsNothing);
    await tester.binding.handlePopRoute();
    await settleIo(tester);
    expect(find.byType(WorkspacePage), findsOneWidget);
    expect(find.byType(TextFileView), findsNothing);
    expect(find.text("a.txt"), findsOneWidget);
  });

  testWidgets("leaving a file with unsaved edits asks first", (tester) async {
    start();
    seed(files: ["a.txt"]);
    await open(tester);
    await tap(tester, "a.txt");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text = "x";
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text("Discard your changes?"), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(find.byType(TextFileView), findsOneWidget);
  });

  testWidgets("a new folder lands in the folder it was asked of, opened", (
    tester,
  ) async {
    start();
    seed(folders: ["src"]);
    await open(tester);

    await menu(tester, "src", "New folder…");
    await tester.enterText(find.byType(TextField), "lib");
    await tester.tap(find.text("Create"));
    await settleIo(tester);

    expect(Directory("$root/src/lib").existsSync(), isTrue);
    expect(find.text("lib"), findsOneWidget);
  });

  testWidgets("a new file lands in the folder it was asked of, open", (
    tester,
  ) async {
    start();
    seed(folders: ["src"]);
    await open(tester);

    await menu(tester, "src", "New file…");
    await tester.enterText(find.byType(TextField), "main.dart");
    await tester.tap(find.text("Create"));
    await settleIo(tester);

    expect(File("$root/src/main.dart").readAsStringSync(), "");
    expect(find.text("main.dart"), findsWidgets);
    expect(find.byType(TextFileView), findsOneWidget);
  });

  testWidgets("the root's bar makes a file at the top, and a taken name is "
      "refused", (tester) async {
    start();
    seed(files: ["notes.md"]);
    File("$root/notes.md").writeAsStringSync("kept");
    await open(tester);

    Future<void> make(String name) async {
      await tester.tap(find.byTooltip("New file"));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text("Create"));
      await settleIo(tester);
    }

    await make("notes.md");
    expect(find.textContaining("already there"), findsOneWidget);
    expect(File("$root/notes.md").readAsStringSync(), "kept");
    // The notice sits over the bar until it times out.
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();

    await make("todo.md");
    expect(File("$root/todo.md").existsSync(), isTrue);
    expect(find.byType(TextFileView), findsOneWidget);
  });

  testWidgets("deleting an entry asks, and a folder goes with its files", (
    tester,
  ) async {
    start();
    seed(files: ["src/a.txt"], folders: ["src"]);
    await open(tester);

    await menu(tester, "src", "Delete");
    expect(find.text("Delete \"src\"?"), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    await settleIo(tester);

    expect(Directory("$root/src").existsSync(), isFalse);
    expect(find.text("Nothing here yet"), findsOneWidget);
  });

  testWidgets("a long press selects, and the selection is deleted together", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt", "b.txt", "c.txt"]);
    await open(tester);

    await tester.longPress(find.text("a.txt"));
    await tester.pump();
    await tester.tap(find.text("b.txt"));
    await tester.pump();
    expect(find.text("2 selected"), findsOneWidget);
    expect(find.byType(Checkbox), findsNWidgets(3));
    // The checkboxes take the menus' place; the icons stay.
    expect(find.byTooltip("More"), findsNothing);
    expect(find.byIcon(Icons.insert_drive_file_outlined), findsNWidgets(3));

    await tester.tap(find.byTooltip("Delete"));
    await tester.pumpAndSettle();
    expect(find.text("Delete 2 items?"), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, "Delete"));
    await settleIo(tester);

    expect(File("$root/a.txt").existsSync(), isFalse);
    expect(File("$root/b.txt").existsSync(), isFalse);
    expect(File("$root/c.txt").existsSync(), isTrue);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets("picking a folder picks what is in it, kept across a fold", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt", "src/b.txt", "src/c.txt"], folders: ["src"]);
    await open(tester);
    await tap(tester, "src");

    await tester.longPress(find.text("b.txt"));
    await tester.pump();
    // Some of src is picked: its box is a dash.
    Checkbox boxOf(String name) => tester.widget(
      find.descendant(
        of: find.widgetWithText(ListTile, name),
        matching: find.byType(Checkbox),
      ),
    );
    expect(boxOf("src").value, isNull);

    // Folded and opened again by its chevron, b.txt is still picked.
    await tester.tap(find.byIcon(Icons.chevron_right));
    await settleIo(tester);
    expect(find.text("b.txt"), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await settleIo(tester);
    expect(boxOf("b.txt").value, isTrue);

    // Picking the last of src's shows src picked, but the selection is still
    // the two files: a Delete takes nothing written into src since.
    await tester.tap(find.text("c.txt"));
    await tester.pump();
    expect(boxOf("src").value, isTrue);
    expect(find.text("2 selected"), findsOneWidget);

    // Unpicking src unpicks all it holds; picking it picks it whole.
    await tester.tap(find.text("src"));
    await tester.pump();
    expect(boxOf("b.txt").value, isFalse);
    await tester.tap(find.text("src"));
    await tester.tap(find.text("a.txt"));
    await tester.pump();
    expect(find.text("2 selected"), findsOneWidget);

    // Unpicking one file of a picked folder keeps the rest picked.
    await tester.tap(find.text("b.txt"));
    await tester.pump();
    expect(boxOf("src").value, isNull);
    expect(boxOf("c.txt").value, isTrue);
  });

  testWidgets("rename moves an entry, and refuses a taken name", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt", "b.txt"]);
    await open(tester);

    await menu(tester, "a.txt", "Rename…");
    await tester.enterText(find.byType(TextField).last, "c.txt");
    await tester.tap(find.widgetWithText(FilledButton, "Rename"));
    await settleIo(tester);
    expect(File("$root/c.txt").existsSync(), isTrue);
    expect(File("$root/a.txt").existsSync(), isFalse);
    expect(find.text("c.txt"), findsOneWidget);

    await menu(tester, "c.txt", "Rename…");
    await tester.enterText(find.byType(TextField).last, "b.txt");
    await tester.tap(find.widgetWithText(FilledButton, "Rename"));
    await settleIo(tester);
    expect(File("$root/c.txt").existsSync(), isTrue);
    expect(File("$root/b.txt").readAsStringSync(), "contents of b.txt");
  });

  testWidgets("a folder renamed open stays open, with what it held", (
    tester,
  ) async {
    start();
    seed(files: ["src/b.txt"], folders: ["src"]);
    await open(tester);
    await tap(tester, "src");
    expect(find.text("b.txt"), findsOneWidget);

    await menu(tester, "src", "Rename…");
    await tester.enterText(find.byType(TextField).last, "lib");
    await tester.tap(find.widgetWithText(FilledButton, "Rename"));
    await settleIo(tester);
    expect(find.text("lib"), findsOneWidget);
    expect(find.text("b.txt"), findsOneWidget);
    expect(File("$root/lib/b.txt").existsSync(), isTrue);
  });

  testWidgets("a file's menu opens it in another app", (tester) async {
    final handoff = FakeFileHandoff();
    start(handoff: handoff);
    seed(files: ["notes.md"]);
    await open(tester);

    await menu(tester, "notes.md", "Open in another app");
    await settleIo(tester);
    expect(handoff.opened, ["$root/notes.md"]);
  });

  testWidgets("Cancel ends a selection without touching anything", (
    tester,
  ) async {
    start();
    seed(files: ["a.txt"]);
    await open(tester);

    await tester.tap(find.byTooltip("Select"));
    await tester.pump();
    expect(find.byType(Checkbox), findsOneWidget);
    await tester.tap(find.byTooltip("Cancel selection"));
    await tester.pump();
    expect(find.byType(Checkbox), findsNothing);
    expect(File("$root/a.txt").existsSync(), isTrue);
  });

  testWidgets("a desktop shows the workspace in its file manager", (
    tester,
  ) async {
    final handoff = FakeFileHandoff.desktop();
    start(handoff: handoff);
    seed(folders: ["src"]);
    await open(tester);

    // The root's, in the bar under the header, and each folder's in its menu.
    expect(find.byTooltip("Show in File Manager"), findsOneWidget);
    await tester.tap(find.byTooltip("Show in File Manager"));
    await settleIo(tester);
    await menu(tester, "src", "Show in File Manager");
    await settleIo(tester);
    expect(handoff.revealed, [root, "$root/src"]);
    expect(find.text("Share…"), findsNothing);
  });

  testWidgets("a phone shares an entry, or a selection, and has no file "
      "manager", (tester) async {
    final handoff = FakeFileHandoff.android();
    start(handoff: handoff);
    seed(files: ["a.txt", "b.txt"]);
    await open(tester);
    expect(find.byTooltip("Show in File Manager"), findsNothing);

    await menu(tester, "a.txt", "Share…");
    await settleIo(tester);
    expect(handoff.exported, [
      ["$root/a.txt"],
    ]);

    await tester.longPress(find.text("b.txt"));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Share"));
    await settleIo(tester);
    expect(handoff.exported.last, ["$root/b.txt"]);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets("a folder that will not read says so, and is tried again", (
    tester,
  ) async {
    start();
    Process.runSync("chmod", ["000", root]);
    addTearDown(() => Process.runSync("chmod", ["755", root]));
    await open(tester);
    expect(find.text("That folder could not be read"), findsOneWidget);
    expect(find.byTooltip("New folder"), findsNothing);

    Process.runSync("chmod", ["755", root]);
    await tester.tap(find.text("Try again"));
    await settleIo(tester);
    expect(find.text("Nothing here yet"), findsOneWidget);
    expect(find.byTooltip("New folder"), findsOneWidget);
  });
}
