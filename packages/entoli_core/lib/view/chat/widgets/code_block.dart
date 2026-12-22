import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";
import "package:markdown/markdown.dart" as md;
import "package:re_highlight/re_highlight.dart";
import "package:re_highlight/styles/github-dark.dart";
import "package:re_highlight/styles/github.dart";

import "../../code_grammars.dart";
import "../../edition.dart";
import "../../fonts.dart";
import "../../selection/copied_block_scope.dart";
import "../../translation.dart";
import "../../widgets/action_icon.dart";
import "../../widgets/dialogs.dart";

/// What `MarkdownBody` is given. One for the app rather than one per message:
/// the builder holds nothing and is read only while markdown is parsed, and
/// sharing it is also what lets the highlighted spans below be shared.
final codeBlockBuilders = <String, MarkdownElementBuilder>{
  "pre": CodeBlockBuilder(),
};

/// Highlighted spans, kept because the same block is highlighted again far more
/// often than it changes: `MarkdownBody` re-parses whenever its style sheet
/// does, and scrolling a block out of the list and back rebuilds it.
///
/// Bounded by count and evicted oldest-first, since what it holds is the text
/// of every block in it.
final _spans =
    <
      ({String code, String? language, TextStyle style, Brightness brightness}),
      TextSpan
    >{};
const _spanCacheLimit = 16;

/// Draws a fenced code block: what it was fenced as, a button that copies it,
/// and the code highlighted underneath.
///
/// A builder rather than `MarkdownBody.syntaxHighlighter`, which is handed the
/// code and nothing else: the language is an attribute of the `code` element
/// inside the `pre`, and the copy button needs somewhere of its own.
class CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final theme = Theme.of(context);
    final language = _languageOf(element);
    // The parser keeps the newline that closed the fence, which would draw as
    // an empty last line.
    final code = element.textContent.replaceFirst(RegExp(r"\n$"), "");
    return CodeBlock(
      code: code,
      language: language,
      span: cachedSpanOf(code, language, theme),
    );
  }

  /// Keyed on everything the span is a function of, [style] included rather
  /// than only the brightness that picks it: a `TextStyle` is value-equal, so
  /// naming it is what stops a palette that changed anything else from being
  /// answered out of the cache.
  static TextSpan cachedSpanOf(String code, String? language, ThemeData theme) {
    final style = codeBlockStyle(theme);
    final key = (
      code: code,
      language: language,
      style: style,
      brightness: theme.brightness,
    );
    final cached = _spans[key];
    if (cached != null) return cached;

    if (_spans.length >= _spanCacheLimit) _spans.remove(_spans.keys.first);
    return _spans[key] = _spanOf(code, language, style, theme.brightness);
  }

  /// The fence's info string, which the parser writes onto the `code` element
  /// as `language-<name>`. An indented block was never fenced and has none.
  static String? _languageOf(md.Element pre) {
    for (final child in pre.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      final css = child.attributes["class"];
      if (css != null && css.startsWith("language-")) {
        return css.substring("language-".length);
      }
    }
    return null;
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

/// What both code styles below are built on, so the two can only differ in
/// what each of them adds. See `monoFamily` for why the face is bundled.
TextStyle _codeFont(ThemeData theme) => TextStyle(
  fontFamily: monoFamily,
  // Mono faces run wider than the prose beside them, so matching the body
  // size makes inline code look larger than the sentence holding it.
  fontSize: theme.textTheme.bodyMedium!.fontSize! * 0.85,
  color: theme.colorScheme.onSurface,
);

/// What inline `code` adds: a surface, so a word in a sentence reads as code.
///
/// A `backgroundColor` paints tight to the glyphs with no room either side,
/// where a builder returning a padded `WidgetSpan` would not wrap with the
/// sentence. **Translucent, not a surface colour**: a paragraph paints its
/// selection highlight first, so an opaque background hid the highlight on
/// inline code; [_inlineCodeTint] of the text colour lets it show through.
TextStyle inlineCodeStyle(ThemeData theme) => _codeFont(theme).copyWith(
  backgroundColor: theme.colorScheme.onSurface.withValues(
    alpha: _inlineCodeTint,
  ),
);

/// How much of the text colour inline code's background carries.
const _inlineCodeTint = 0.08;

/// What a block adds: room between the lines, because a block is read as lines
/// where an inline span is read as part of a sentence. Public because the
/// composer sets its field in it while a `!` command is being typed, so what is
/// about to run looks like what it is.
TextStyle codeBlockStyle(ThemeData theme) =>
    _codeFont(theme).copyWith(height: 1.45);

/// The surface a code block sits on, above the page behind it. It belongs to
/// the markdown style sheet rather than to the block: `pre` is wrapped in the
/// sheet's `codeblockDecoration` whether or not a builder drew inside it.
BoxDecoration codeBlockDecoration(ThemeData theme) => BoxDecoration(
  color: theme.colorScheme.surfaceContainer,
  borderRadius: BorderRadius.circular(Corners.control),
  border: Border.all(color: theme.colorScheme.outlineVariant),
);

/// One fenced block, already highlighted by [CodeBlockBuilder] while the
/// markdown is parsed, so a scroll frame redraws it without running a grammar.
class CodeBlock extends StatelessWidget {
  const CodeBlock({
    super.key,
    required this.code,
    required this.language,
    this.span,
  });

  final String code;
  final String? language;

  /// Omit where there is nothing to highlight — a command's output is not a
  /// language — and the cache answers with the plain span. Handed in by the
  /// markdown builder, which has it in hand from the parse.
  final TextSpan? span;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      // The bar is the block's chrome rather than anything the model said,
      // so a drag across the reply must not put the language name on the
      // clipboard — the rule the labels above the bubble already keep.
      SelectionContainer.disabled(child: _bar(context)),
      SidewaysScroll(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        // Says it is code, and which, to a selection copying it: what was
        // fenced is not in the words.
        child: CopiedBlockScope.code(
          language: language,
          child: Text.rich(
            span ??
                CodeBlockBuilder.cachedSpanOf(
                  code,
                  language,
                  Theme.of(context),
                ),
          ),
        ),
      ),
    ],
  );

  Widget _bar(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 4),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          Expanded(
            child: Text(
              language ?? "",
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          // The snack bar copying a message already shows, rather than an icon
          // that turns into a tick: one answer to the one event, and no timer
          // for this to own.
          ActionIcon(
            icon: Icons.copy_outlined,
            tooltip: context.tr.view.copyCode,
            onPressed: () => copyToClipboard(
              context,
              code,
              said: context.tr.view.codeCopied,
            ),
          ),
        ],
      ),
    );
  }
}

/// A long line scrolls rather than wrapping, since a wrapped one is no longer
/// the code that was written — nor the formula, which is the other thing set in
/// it. Stateful for the controller alone: a `Scrollbar` and the view it reports
/// on have to be given the same one.
///
/// **What it holds is selected as part of the page around it.** A scroll view is
/// a selection container of its own, so the registrar above is handed straight
/// through, and the lines inside register with the same container as the
/// paragraphs either side of them.
class SidewaysScroll extends StatefulWidget {
  const SidewaysScroll({
    super.key,
    this.padding = EdgeInsets.zero,
    required this.child,
  });

  final EdgeInsets padding;
  final Widget child;

  @override
  State<SidewaysScroll> createState() => _SidewaysScrollState();
}

class _SidewaysScrollState extends State<SidewaysScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final registrar = SelectionContainer.maybeOf(context);
    return Scrollbar(
      controller: _controller,
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: registrar == null
            ? widget.child
            : SelectionRegistrarScope(
                registrar: registrar,
                child: widget.child,
              ),
      ),
    );
  }
}
