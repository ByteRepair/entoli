import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../model/reply_markdown.dart";
import "../../../transcript/handoff.dart" show linkOpenerProvider;
import "code_block.dart";
import "code_highlighter.dart";
import "math_block.dart";
import "reply_style.dart";

void openMarkdownLink(BuildContext context, String href) {
  final uri = Uri.tryParse(href);
  if (uri == null) return;
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(linkOpenerProvider).open(context, uri);
}

/// Markdown as the app sets it, wherever it is shown — a reply, a skill, a file
/// in the workspace, a README: the reply's style sheet, code blocks, formulas
/// drawn, and the grammar [ReplyMarkdown] reads. One widget so a page showing
/// markdown cannot get some of that and not the rest.
///
/// Owns the style sheet so a parent's build does not rebuild it on every
/// scroll frame; it is rebuilt in `didChangeDependencies`, so a palette change
/// reaches it.
class MarkdownText extends StatefulWidget {
  const MarkdownText(this.data, {super.key, this.onTapLink});

  final String data;

  /// Handed the link's target; a link with none is not reported.
  final ValueChanged<String>? onTapLink;

  @override
  State<MarkdownText> createState() => _MarkdownTextState();
}

class _MarkdownTextState extends State<MarkdownText> {
  late MarkdownStyleSheet _styleSheet;

  /// This widget's own: a formula's tree may be drawn in one place alone.
  final _formulas = MathBuilders();
  late final _builders = <String, MarkdownElementBuilder>{
    "pre": CodeBlockBuilder(CodeHighlighter.shared),
    ..._formulas.builders,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _styleSheet = replyStyleSheet(Theme.of(context));
  }

  // No `selectable`, and no container of its own: the fragments register with
  // whatever container is above, which is what makes a drag run from the first
  // paragraph to the last — `selectable` builds a `SelectableText` per element,
  // each a selection region to itself, which is what made a selection stop at
  // the paragraph it started in.
  @override
  Widget build(BuildContext context) {
    // The body below re-parses in this build, and counts its formulas from
    // the first again.
    _formulas.restart();
    return MarkdownBody(
      data: widget.data,
      styleSheet: _styleSheet,
      builders: _builders,
      extensionSet: ReplyMarkdown.shared.extensionSet,
      bulletBuilder: _bullet,
      onTapLink: (text, href, title) {
        if (href != null) widget.onTapLink?.call(href);
      },
    );
  }

  /// The bullets are chrome, like a code block's bar: on screen, but not part
  /// of what a drag picks up. A builder replaces a numbered list's numbers too,
  /// so it draws them.
  Widget _bullet(MarkdownBulletParameters parameters) =>
      SelectionContainer.disabled(
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(
            parameters.style == BulletStyle.orderedList
                ? "${parameters.index + 1}."
                : "•",
            style: _styleSheet.listBullet,
            textAlign: TextAlign.center,
          ),
        ),
      );
}
