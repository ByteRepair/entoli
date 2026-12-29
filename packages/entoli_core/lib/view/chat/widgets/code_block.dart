import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";
import "package:markdown/markdown.dart" as md;

import "../../selection/copied_block_scope.dart";
import "../../translation.dart";
import "../../widgets/action_icon.dart";
import "../../widgets/dialogs.dart";
import "code_highlighter.dart";
import "find_highlight.dart";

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
      span: CodeHighlighter.shared.spanOf(code, language, theme),
    );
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
}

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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The bar is the block's chrome rather than anything the model said,
        // so a drag across the reply must not put the language name on the
        // clipboard — the rule the labels above the bubble already keep.
        SelectionContainer.disabled(child: FindExcluded(child: _bar(context))),
        SidewaysScroll(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          // Says it is code, and which, to a selection copying it: what was
          // fenced is not in the words.
          child: CopiedBlockScope.code(
            language: language,
            child: Text.rich(
              span ?? CodeHighlighter.shared.spanOf(code, language, theme),
            ),
          ),
        ),
      ],
    );
  }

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
