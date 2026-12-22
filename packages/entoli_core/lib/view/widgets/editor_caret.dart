import "package:re_editor/re_editor.dart";

sealed class Caret {
  const Caret();

  /// Before the first word: where a controller puts it anyway.
  static const Caret start = _AtStart();

  static const Caret end = _AtEnd();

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
  void place(CodeLineEditingController controller) =>
      controller.moveCursorToPageEnd();
}
