import "package:flutter/material.dart";
import "package:re_editor/re_editor.dart";

import "../chat/widgets/code_style.dart" show codeBlockStyle;
import "../chat/widgets/reply_style.dart" show replyProseStyle;

sealed class EditorLook {
  const EditorLook();

  TextStyle textStyle(ThemeData theme);

  /// Around the text, narrower on a gutter's side.
  EdgeInsets get padding;

  CodeIndicatorBuilder? gutter(TextStyle text, ColorScheme scheme);
}

final class CodeLook extends EditorLook {
  const CodeLook();

  @override
  TextStyle textStyle(ThemeData theme) => codeBlockStyle(theme);

  @override
  EdgeInsets get padding => const EdgeInsets.fromLTRB(4, 8, 16, 8);

  @override
  CodeIndicatorBuilder gutter(TextStyle text, ColorScheme scheme) =>
      (context, editing, chunks, notifier) => Row(
        children: [
          DefaultCodeLineNumber(
            controller: editing,
            notifier: notifier,
            textStyle: text.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            focusedTextStyle: text.copyWith(color: scheme.onSurface),
          ),
        ],
      );
}

final class ProseLook extends EditorLook {
  const ProseLook();

  @override
  TextStyle textStyle(ThemeData theme) => replyProseStyle(theme);

  @override
  EdgeInsets get padding =>
      const EdgeInsets.symmetric(horizontal: 16, vertical: 8);

  @override
  CodeIndicatorBuilder? gutter(TextStyle text, ColorScheme scheme) => null;
}
