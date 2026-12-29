# Formulas

See `AGENTS.md` for the section index.

## Formulas

TeX is drawn wherever `MarkdownText` is, by `flutter_math_fork` — KaTeX's layout
in pure Dart, its fonts bundled, nothing native. `$…$` and `\(…\)` set a formula
in the sentence; `$$…$$` and `\[…\]` set it on a line of its own, centred and
scrolling sideways when wider than the column, as a code block does.

The delimiters are read in `model/math_syntax.dart`, as markdown syntaxes rather
than a pass over the finished text, so nothing inside a formula is taken for
markdown first: `a_b_c` is not italics, and a line of a multi-line formula
starting `- ` is not a list. The block rule is there for that last case. A `$`
is maths only by Pandoc's rule — a non-space after the opening one, a non-space
before the closing one, no digit after it — which is what keeps "$5 and $10"
prose. The copy parses with the same syntaxes, so a formula copies as the TeX it
was written as, delimiters and all.

An inline formula is a `Text.rich` holding one `WidgetSpan`, because the builder
merges a `Text`'s spans into the paragraph and lays any other widget beside it
in a `Wrap`, which breaks the line around it. TeX the parser refuses is shown as
it was written. A formula is selected whole and copies as its TeX; see "Selecting
a reply, and copying it" in `packages/entoli_core/lib/view/chat/selection.md`.

The renderer and the copy read one grammar, `ReplyMarkdown` in
`model/reply_markdown.dart` — its `extensionSet` for the renderer, its `parse`
for the copy, so both read GitHub's extensions with the maths ahead of them.
Parsed TeX is kept the way a code block's spans are, and for the same re-parse
on every frame of a cross-fade — keyed on the TeX, since the tree carries no
style, so a theme change keeps every entry. **But a tree is drawn in one place
at a time**: `flutter_math_fork` keeps the widget it built on each node, an
equation row's with a `GlobalKey` in it, so one tree drawn twice fails layout
and blanks the whole chat — which v7.3.0 did to any chat with the same formula
twice. So the trees are each `MarkdownText`'s own (`MathBuilders`), never shared
with another reply, and one per occurrence: the second `$x$` is the second tree
for `x`, counted from the first again at every build. A wide display formula
scrolls in `SidewaysScroll`, the code block's own scroller, scrollbar and all.
