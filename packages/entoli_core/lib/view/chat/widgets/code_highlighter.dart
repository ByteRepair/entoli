import "package:flutter/material.dart";
import "package:re_highlight/re_highlight.dart";
import "package:re_highlight/styles/github-dark.dart";
import "package:re_highlight/styles/github.dart";

import "../../code_grammars.dart";
import "code_style.dart";

/// Highlighted spans, kept because the same block is highlighted again far more
/// often than it changes: `MarkdownBody` re-parses whenever its style sheet
/// does, and scrolling a block out of the list and back rebuilds it.
///
/// Bounded by count and evicted oldest-first, since what it holds is the text
/// of every block in it.
final class CodeHighlighter {
  CodeHighlighter._();

  static final shared = CodeHighlighter._();

  static const _cacheLimit = 16;
  final _spans =
      <
        ({
          String code,
          String? language,
          TextStyle style,
          Brightness brightness,
        }),
        TextSpan
      >{};

  /// Keyed on everything the span is a function of, the style included rather
  /// than only the brightness that picks it: a `TextStyle` is value-equal, so
  /// naming it is what stops a palette that changed anything else from being
  /// answered out of the cache.
  TextSpan spanOf(String code, String? language, ThemeData theme) {
    final style = codeBlockStyle(theme);
    final brightness = theme.brightness;
    final key = (
      code: code,
      language: language,
      style: style,
      brightness: brightness,
    );
    final cached = _spans[key];
    if (cached != null) return cached;

    if (_spans.length >= _cacheLimit) _spans.remove(_spans.keys.first);
    return _spans[key] = _spanOf(code, language, style, brightness);
  }

  /// The code as one span. Plain for a language nothing here knows — the
  /// highlighter throws on a name it was not given — and plain again for a run
  /// that broke off, where what was emitted is only the code up to the break.
  /// `result.illegal` is not the second of those: it is only ever set behind
  /// `ignoreIllegals`, which is on.
  static TextSpan _spanOf(
    String code,
    String? language,
    TextStyle style,
    Brightness brightness,
  ) {
    final plain = TextSpan(text: code, style: style);
    if (language == null || highlighter.getLanguage(language) == null) {
      return plain;
    }

    final result = highlighter.highlight(code: code, language: language);
    if (result.errorRaised != null) return plain;

    // github and github-dark for their token colours. Their `root` entry is
    // ignored by the renderer: the surface comes from the app's own scheme, so
    // a block belongs to the page it is on rather than to highlight.js.
    final renderer = TextSpanRenderer(
      style,
      brightness == Brightness.dark ? githubDarkTheme : githubTheme,
    );
    result.render(renderer);
    return renderer.span ?? plain;
  }
}
