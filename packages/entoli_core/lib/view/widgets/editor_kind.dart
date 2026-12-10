import "editor_style.dart";
import "editor_toolbar.dart";

/// What sort of editor one is: the buttons it has, and how its text is set
/// and typed.
class EditorKind {
  const EditorKind({required this.toolbar, required this.style});

  static const file = EditorKind(
    toolbar: EditorToolbar.file,
    style: CodeStyle(),
  );

  static const message = EditorKind(
    toolbar: EditorToolbar.message,
    style: ProseStyle(),
  );

  final EditorToolbar toolbar;
  final EditorStyle style;
}
