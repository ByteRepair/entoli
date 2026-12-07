import "package:entoli_core/view/widgets/editor_completion.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:re_editor/re_editor.dart";

import "../harness.dart";

/// Completes `#tag`s wherever a word begins, from a fixed list; Tags in the
/// Insert menu types a `#` at the caret.
class _Tags extends CompletionSource {
  const _Tags();

  static const _all = ["alpha", "alpine", "beta"];

  @override
  List<CompletionItem> complete(CompletionRequest request) {
    final (:text, :caret) = request;
    var start = caret;
    while (start > 0 && !" \n".contains(text[start - 1])) {
      start--;
    }
    if (start == caret || text[start] != "#") return const [];
    final typed = text.substring(start + 1, caret);
    return [
      for (final tag in _all)
        if (tag.startsWith(typed))
          CompletionItem(
            label: "#$tag",
            edit: TextEdit(
              start: start,
              end: caret,
              replacement: "#$tag ",
              caret: start + tag.length + 2,
            ),
          ),
    ];
  }

  @override
  List<CompletionStarter> get starters => [
    CompletionStarter(
      label: "Tags",
      edit: (request) => TextEdit(
        start: request.caret,
        end: request.caret,
        replacement: "#",
        caret: request.caret + 1,
      ),
    ),
  ];
}

void main() {
  group("TextEdit.between", () {
    test("is the one replacement between two texts", () {
      final edit = TextEdit.between(
        "say @ex now",
        "say @explore  now",
        caret: 13,
      );
      expect((edit.start, edit.end, edit.replacement), (7, 7, "plore "));
    });

    test("of equal texts replaces nothing", () {
      final edit = TextEdit.between("same", "same", caret: 1);
      expect((edit.start, edit.end, edit.replacement), (4, 4, ""));
    });
  });

  group("EditorCompletion", () {
    late CodeLineEditingController editor;
    late EditorCompletion completion;

    setUp(() {
      editor = CodeLineEditingController();
      completion = EditorCompletion(editor, const _Tags());
    });

    tearDown(() {
      completion.dispose();
      editor.dispose();
    });

    void type(String text) {
      editor.text = text;
      final last = editor.codeLines.length - 1;
      editor.selection = CodeLineSelection.collapsed(
        index: last,
        offset: editor.codeLines[last].text.length,
      );
    }

    List<String> labels() => [for (final i in completion.items) i.label];

    test("opens on what the source completes, and only there", () {
      type("plain words");
      expect(completion.isOpen, isFalse);
      type("plain #al");
      expect(labels(), ["#alpha", "#alpine"]);
    });

    test("takes the highlighted row on a later line, caret after it", () {
      type("first line\nthen #al");
      completion
        ..move(1)
        ..accept();
      expect(editor.text, "first line\nthen #alpine ");
      expect(
        (editor.selection.extentIndex, editor.selection.extentOffset),
        (1, 13),
      );
      expect(completion.isOpen, isFalse);
    });

    test("the highlight wraps both ways", () {
      type("#al");
      completion.move(-1);
      expect(completion.highlighted, 1);
      completion.move(1);
      expect(completion.highlighted, 0);
    });

    test("dismissed stays shut until the text changes", () {
      type("#al");
      completion.dismiss();
      expect(completion.isOpen, isFalse);
      type("#al");
      expect(completion.isOpen, isFalse);
      type("#alp");
      expect(labels(), ["#alpha", "#alpine"]);
    });

    test("a starter types its trigger and opens the menu", () {
      type("note ");
      completion.start(completion.starters.single);
      expect(editor.text, "note #");
      expect(labels(), ["#alpha", "#alpine", "#beta"]);
    });

    test("a selection is no place to complete", () {
      type("#al");
      editor.selection = const CodeLineSelection(
        baseIndex: 0,
        baseOffset: 0,
        extentIndex: 0,
        extentOffset: 3,
      );
      expect(completion.isOpen, isFalse);
    });
  });

  // re_editor reads keys through its shortcuts only on a desktop; a phone's
  // menu is tapped.
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  group("in the editor", () {
    late TestApp app;
    setUp(() => app = TestApp.create());
    tearDown(() => app.dispose());

    Future<CodeLineEditingController> open(WidgetTester tester) async {
      await app.pump(
        tester,
        const TextFilePage(
          document: DraftDocument(text: ""),
          name: "Notes",
          completions: _Tags(),
        ),
      );
      await settleIo(tester);
      return tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;
    }

    Future<void> typeIn(
      WidgetTester tester,
      CodeLineEditingController editor,
      String text,
    ) async {
      editor
        ..text = text
        ..selection = CodeLineSelection.collapsed(
          index: 0,
          offset: text.length,
        );
      await tester.pump();
    }

    testWidgets("arrows move the highlight and return takes it", (
      tester,
    ) async {
      final editor = await open(tester);
      await typeIn(tester, editor, "#al");
      expect(find.text("#alpine"), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(editor.text, "#alpine ");
      expect(find.text("#alpha"), findsNothing);
    }, variant: desktop);

    testWidgets("tab takes it too, and escape shuts it with no edit", (
      tester,
    ) async {
      final editor = await open(tester);
      await typeIn(tester, editor, "#be");
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(editor.text, "#beta ");

      await typeIn(tester, editor, "#al");
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text("#alpha"), findsNothing);
      expect(editor.text, "#al");
    }, variant: desktop);

    testWidgets("a row is taken by a tap, and Insert opens the menu", (
      tester,
    ) async {
      final editor = await open(tester);
      await tester.tap(find.byTooltip("Insert"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Tags"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("#beta"));
      await tester.pump();
      expect(editor.text, "#beta ");
    });
  });
}
