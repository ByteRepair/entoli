import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "page_bar.dart";
import "editor_caret.dart";
import "editor_look.dart";
import "editor_toolbar.dart";
import "editor_typing.dart";

/// What sort of editor one is: its buttons, how its text is set and typed,
/// and where its caret starts.
class EditorKind {
  const EditorKind({
    required this.toolbar,
    required this.look,
    required this.typing,
    this.caret = Caret.start,
  });

  static const file = EditorKind(
    toolbar: EditorToolbar.file,
    look: CodeLook(),
    typing: PreferredTyping(),
  );

  /// A prompt or instructions: a file's buttons, a message's look.
  static const prompt = EditorKind(
    toolbar: EditorToolbar.file,
    look: ProseLook(),
    typing: PreferredTyping(),
  );

  /// A chat message, edited to be sent again.
  static const message = EditorKind(
    toolbar: EditorToolbar.message,
    look: ProseLook(),
    typing: ComposerTyping(),
    caret: Caret.end,
  );

  final EditorToolbar toolbar;
  final EditorLook look;
  final EditorTyping typing;
  final Caret caret;

  /// The bar's buttons, with the settings its typing offers in More.
  List<PageAction> actions(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor, {
    required bool spread,
  }) => toolbar.actions(
    context,
    ref,
    editor,
    spread: spread,
    settings: typing.tools,
  );
}
