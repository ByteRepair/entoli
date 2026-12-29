# The reply, and the scrolling list

What a reply is set as and the list that scrolls the conversation: the
markdown style sheet, the formula and code-block renderers, `ConversationView`
and the chapter rail. Drawn by the widgets in this directory. Each subject is
written out in a note beside this one; this file is the index.

## How a reply is set

**Markdown anywhere is `MarkdownText`** (`markdown_text.dart`) — the one place a
`MarkdownBody` is built, carrying one style sheet per theme (`replyStyleSheet`,
`reply_style.dart`), the code-block and formula builders, the grammar the copy
reads and the bullets drawn as chrome. Code is set in a bundled Roboto Mono
(`packages/entoli_core/lib/view/fonts.dart`), subset to Latin, its licence read
into `LicenseRegistry`.

See `packages/entoli_core/lib/view/chat/widgets/markdown.md` — "How a reply is
set". Read it for the style sheet's overrides (inline code, headings, the rule,
quotes, prose), the bundled face, its subsetting and its licence.

## Formulas

TeX is drawn wherever `MarkdownText` is, by `flutter_math_fork`, in the sentence
or on a line of its own; the delimiters are read as markdown syntaxes
(`model/math_syntax.dart`), and one grammar feeds the renderer and the copy.

See `packages/entoli_core/lib/view/chat/widgets/formulas.md` — "Formulas". Read
it for the delimiters, the copy, the kept trees and why a tree is drawn in one
place at a time.

## Code blocks

A fenced block is `code_block.dart`'s: a bar naming the fence with a copy
button, the code highlighted underneath and scrolling sideways — highlighted
while the markdown is parsed and kept in a cache (`code_highlighter.dart`),
using `re_highlight`'s grammars.

See `packages/entoli_core/lib/view/chat/widgets/code-blocks.md` — "Code blocks".
Read it for the cache, the registered grammars, the token colours and the one
thing the style sheet still decides about a `pre`.

## The scrolling list

**The scrolling list is `ConversationView`** (`conversation_view.dart`), with
**the chapter rail** (`chapter_rail.dart`) in the margin or in an `EdgeDrawer`:
a `SuperListView` reading the chat's view state from the host, the glides, jump
to latest and the turn's follow.

See `packages/entoli_core/lib/view/chat/widgets/scrolling-list.md` — "The
scrolling list". Read it for the rail, the list, the glides, the settle at the
end, the follow and the keyboard dismissal.

## A find's highlight

A bubble's matches are painted behind what it said, by `FindHighlight`
(`find_highlight.dart`), and a step scrolls to the occurrence itself.

See `packages/entoli_core/lib/view/chat/widgets/find-highlight.md` — "A find's
highlight". Read it for what is searched as drawn, `FindExcluded`, the rects
kept, `activeRect`, `revealHighlight` and `revealMessage(highlight:)`.
