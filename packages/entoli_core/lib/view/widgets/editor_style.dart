import "package:flutter/material.dart";

import "../../model/editor_preferences.dart";
import "../chat/widgets/code_block.dart" show codeBlockStyle;

/// How an editor's text is set and typed.
sealed class EditorStyle {
  const EditorStyle({this.family});

  /// The font the text is set in, or null for the style's own.
  final String? family;

  /// Whether wrapping and auto-correct are the user's to pick, rather than
  /// always on.
  bool get followsPreferences;

  bool wraps(EditorPreferences preferences) =>
      !followsPreferences || preferences.wrap;

  bool autocorrects(EditorPreferences preferences) =>
      !followsPreferences || preferences.autocorrect;

  TextStyle textStyle(ThemeData theme) =>
      _base(theme).copyWith(fontFamily: family);

  TextStyle _base(ThemeData theme);
}

/// A file's text, set as a code block is.
final class CodeStyle extends EditorStyle {
  const CodeStyle({super.family});

  @override
  bool get followsPreferences => true;

  @override
  TextStyle _base(ThemeData theme) => codeBlockStyle(theme);
}

/// Words, such as a chat message, set as the composer sets them.
final class ProseStyle extends EditorStyle {
  const ProseStyle({super.family});

  @override
  bool get followsPreferences => false;

  @override
  TextStyle _base(ThemeData theme) => theme.textTheme.bodyLarge!;
}
