import "package:flutter/widgets.dart";
import "package:re_editor/re_editor.dart";

/// Where the caret is when an editor opens.
sealed class Caret {
  const Caret();

  /// Before the first word: where a controller puts it anyway.
  static const Caret start = _AtStart();

  /// After the last word, to carry on writing.
  static const Caret end = _AtEnd();

  /// Puts [controller]'s caret here, before the editor is laid out.
  void place(CodeLineEditingController controller);
}

final class _AtStart extends Caret {
  const _AtStart();

  @override
  void place(CodeLineEditingController controller) {}
}

final class _AtEnd extends Caret {
  const _AtEnd();

  @override
  void place(CodeLineEditingController controller) {
    controller.moveCursorToPageEnd();
    // Unlaid, the editor cannot scroll there yet.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => controller.makeCursorVisible(),
    );
  }
}
