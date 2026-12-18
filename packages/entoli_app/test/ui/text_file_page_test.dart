import "dart:io";

import "package:entoli_app/core/platform/form_factor.dart" show isPhone;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:re_editor/re_editor.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/editor_preferences.dart";
import "package:entoli_core/model/workspace.dart";
import "package:entoli_core/transcript/storage.dart";
import "package:entoli_core/view/chat/widgets/reply_style.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/widgets/editor_completion.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;
  late String root;

  void start({FakeFileHandoff? handoff}) {
    app = TestApp.create(handoff: handoff);
    root = app.config.projectWorkspaceDir();
    Directory(root).createSync(recursive: true);
  }

  tearDown(() => app.dispose());

  File seed(String name, [String? text]) =>
      File("$root/$name")..writeAsStringSync(text ?? "contents of $name");

  FileDocument document(String path) =>
      FileDocument(path, workspace: app.container.read(workspaceProvider));

  Future<void> view(
    WidgetTester tester,
    String name, {
    bool popsBinary = false,
  }) async {
    await app.pump(
      tester,
      TextFilePage(
        document: document("$root/$name"),
        name: name,
        popsBinary: popsBinary,
      ),
    );
    await settleIo(tester);
  }

  CodeEditor editor(WidgetTester tester) =>
      tester.widget<CodeEditor>(find.byType(CodeEditor));

  CodeLineEditingController text(WidgetTester tester) =>
      editor(tester).controller!;

  Future<void> more(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip("More"));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item));
    await settleIo(tester);
  }

  /// Whether the More menu offers [item], leaving it closed.
  Future<bool> offers(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip("More"));
    await tester.pumpAndSettle();
    final offered = find.text(item).evaluate().isNotEmpty;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    return offered;
  }

  testWidgets("one no longer to be changed keeps what was typed, unsaved", (
    tester,
  ) async {
    start();
    final file = seed("main.dart");
    final readOnly = ValueNotifier(false);
    addTearDown(readOnly.dispose);
    await app.pump(
      tester,
      ValueListenableBuilder(
        valueListenable: readOnly,
        builder: (_, readOnly, _) => TextFileView(
          document: document(file.path),
          name: "main.dart",
          readOnly: readOnly,
        ),
      ),
    );
    await settleIo(tester);
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    text(tester).text = "typed";
    readOnly.value = true;
    await tester.pump();

    await tester.tap(find.byTooltip("Save"));
    await settleIo(tester);
    expect(text(tester).text, "typed");
    expect(file.readAsStringSync(), "contents of main.dart");
  });

  testWidgets("is read, not edited, until Edit", (tester) async {
    start();
    seed("main.dart");
    await view(tester, "main.dart");

    expect(editor(tester).readOnly, isTrue);
    expect(text(tester).text, "contents of main.dart");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    expect(editor(tester).readOnly, isFalse);
    expect(find.byTooltip("Save"), findsOneWidget);
    expect(find.byTooltip("Preview"), findsOneWidget);
  });

  testWidgets("markdown is rendered until Edit", (tester) async {
    start();
    seed("README.md", "# Title");
    await view(tester, "README.md");
    expect(find.byType(MarkdownText), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);
  });

  testWidgets("an edit marks the title, is saved back, and leaving with one "
      "unsaved asks", (tester) async {
    start();
    final file = seed("notes.txt");
    await view(tester, "notes.txt");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    text(tester).text = "changed";
    await tester.pump();
    expect(find.text("notes.txt •"), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text("Discard your changes?"), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip("Save"));
    await settleIo(tester);
    expect(file.readAsStringSync(), "changed");
    expect(find.text("notes.txt"), findsOneWidget);
  });

  testWidgets("Ctrl+S saves while editing", (tester) async {
    start();
    final file = seed("notes.txt");
    await view(tester, "notes.txt");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    text(tester).text = "typed";
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo(tester);
    expect(file.readAsStringSync(), "typed");
  });

  testWidgets("a file of mixed line breaks is not changed by opening it", (
    tester,
  ) async {
    start();
    seed("mixed.txt", "one\r\ntwo\nthree");
    await view(tester, "mixed.txt");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    expect(find.text("mixed.txt"), findsOneWidget);
    expect(find.text("mixed.txt •"), findsNothing);
  });

  testWidgets("the More menu unwraps lines and copies the text", (
    tester,
  ) async {
    start();
    seed("notes.txt");
    final copied = clipboard(tester);
    await view(tester, "notes.txt");

    expect(editor(tester).wordWrap, isTrue);
    await more(tester, "Wrap lines");
    expect(editor(tester).wordWrap, isFalse);

    await more(tester, "Copy");
    expect(copied, ["contents of notes.txt"]);
  });

  testWidgets("one past the limit is not shown, only opened or copied", (
    tester,
  ) async {
    final handoff = FakeFileHandoff();
    start(handoff: handoff);
    seed("big.log", "x" * (textViewLimit + 1));
    final copied = clipboard(tester);
    await view(tester, "big.log");

    expect(find.text("Too large to show here"), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);
    expect(find.byTooltip("More"), findsNothing);
    expect(find.byTooltip("Edit"), findsNothing);

    await tester.tap(find.text("Copy text"));
    await settleIo(tester);
    expect(copied.single.length, textViewLimit + 1);
    await tester.tap(find.text("Open in another app"));
    await settleIo(tester);
    expect(handoff.opened, ["$root/big.log"]);
  });

  testWidgets("bytes that are not text go to another app from the explorer", (
    tester,
  ) async {
    final handoff = FakeFileHandoff();
    start(handoff: handoff);
    File("$root/data.txt").writeAsBytesSync([0, 1, 2]);
    await app.pump(
      tester,
      WorkspacePage(
        workspace: app.container.read(workspaceProvider),
        root: root,
        title: "Chat workspace",
      ),
    );
    await settleIo(tester);
    await tester.tap(find.text("data.txt"));
    await settleIo(tester);
    expect(find.byType(TextFileView), findsNothing);
    expect(handoff.opened, ["$root/data.txt"]);
  });

  testWidgets("opened elsewhere, bytes that are not text are said", (
    tester,
  ) async {
    start();
    File("$root/data.txt").writeAsBytesSync([0, 1, 2]);
    await view(tester, "data.txt");
    expect(find.text("That file could not be read"), findsOneWidget);
    expect(find.text("It is not a text file."), findsOneWidget);
    expect(find.text("Try again"), findsOneWidget);
  });

  testWidgets("what was picked is what the next file opens with", (
    tester,
  ) async {
    start();
    app.seedSettings(
      AppSettings(editor: const EditorPreferences(wrap: false, textScale: 2)),
    );
    seed("one.txt");
    seed("two.txt");
    await view(tester, "one.txt");
    expect(editor(tester).wordWrap, isFalse);
    final enlarged = editor(tester).style!.fontSize!;

    await more(tester, "Wrap lines");
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    await more(tester, "Auto-correct");
    expect(
      AppSettings.load(app.config).editor,
      const EditorPreferences(textScale: 2, autocorrect: true),
    );

    await view(tester, "two.txt");
    expect(editor(tester).wordWrap, isTrue);
    expect(editor(tester).style!.fontSize, enlarged);
  });

  testWidgets("auto-correct is a phone's, in More while editing", (
    tester,
  ) async {
    start();
    seed("notes.txt");
    await view(tester, "notes.txt");
    expect(await offers(tester, "Auto-correct"), isFalse);
    await tester.tap(find.byTooltip("Edit"));
    await tester.pump();
    expect(await offers(tester, "Auto-correct"), isPhone);
  }, variant: TargetPlatformVariant.all());

  testWidgets("a toggle out of More shows whether it is on", (tester) async {
    start();
    seed("notes.txt");
    await app.pump(
      tester,
      TextFileView(
        document: document("$root/notes.txt"),
        name: "notes.txt",
        spreadMenu: true,
      ),
    );
    await settleIo(tester);
    final primary = Theme.of(
      tester.element(find.byType(CodeEditor)),
    ).colorScheme.primary;
    Color? wrapColour() => tester
        .widget<Icon>(
          find.descendant(
            of: find.byTooltip("Wrap lines"),
            matching: find.byType(Icon),
          ),
        )
        .color;

    expect(wrapColour(), primary);
    await tester.tap(find.byTooltip("Wrap lines"));
    await settleIo(tester);
    expect(wrapColour(), isNot(primary));
  });

  testWidgets("a file opens with the caret at its start", (tester) async {
    start();
    seed("notes.txt", "one\ntwo");
    await view(tester, "notes.txt");
    expect(
      text(tester).selection,
      const CodeLineSelection.collapsed(index: 0, offset: 0),
    );
  });

  testWidgets("a message opens with the caret after its last word", (
    tester,
  ) async {
    start();
    await app.pump(
      tester,
      const TextFilePage(
        document: DraftDocument(text: "Hello\nworld"),
        name: "Edit message",
        kind: EditorKind.message,
      ),
    );
    await settleIo(tester);
    expect(
      text(tester).selection,
      const CodeLineSelection.collapsed(index: 1, offset: 5),
    );
  });

  testWidgets("Alt+W in a message leaves how files wrap alone", (tester) async {
    start();
    await app.pump(
      tester,
      const TextFilePage(
        document: DraftDocument(text: "Hello"),
        name: "Edit message",
        kind: EditorKind.message,
      ),
    );
    await settleIo(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settleIo(tester);
    expect(AppSettings.load(app.config).editor.wrap, isTrue);
    expect(editor(tester).wordWrap, isTrue);
  });

  testWidgets("a message has only Insert, Copy and Send, set as a bubble is", (
    tester,
  ) async {
    start();
    await app.pump(
      tester,
      const TextFilePage(
        document: DraftDocument(text: "Hello"),
        name: "Edit message",
        kind: EditorKind.message,
        completions: _Starters(),
      ),
    );
    await settleIo(tester);

    expect(
      [
        for (final button in tester.widgetList<IconButton>(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
        ))
          button.tooltip,
      ],
      ["Insert", "Copy", "Send"],
    );
    expect(find.byIcon(Icons.send), findsOneWidget);
    final bubble = replyProseStyle(
      Theme.of(tester.element(find.byType(CodeEditor))),
    );
    expect(editor(tester).style!.fontFamily, bubble.fontFamily);
    expect(editor(tester).style!.fontHeight, bubble.height);
    expect(editor(tester).indicatorBuilder, isNull);
  });

  testWidgets("a file's lines are numbered", (tester) async {
    start();
    seed("notes.txt");
    await view(tester, "notes.txt");
    expect(editor(tester).indicatorBuilder, isNotNull);
  });
}

class _Starters extends CompletionSource {
  const _Starters();

  @override
  List<CompletionItem> complete(CompletionRequest request) => const [];

  @override
  List<CompletionStarter> get starters => [
    CompletionStarter(
      label: "Skill",
      edit: (request) => TextEdit(
        start: request.caret,
        end: request.caret,
        replacement: "/",
        caret: request.caret + 1,
      ),
    ),
  ];
}
