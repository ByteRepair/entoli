# Selecting a reply, and copying it

How a selection over a message is made, and everything a copy of it passes
through.

The **message** is one `RichSelectionArea`
(`packages/entoli_core/lib/view/selection/`): a `SelectionArea` with one
`SelectionContainer` under it and nothing between that and the fragments —
heading, paragraph, list item, code line, formula — so a drag runs from the
first paragraph to the last, and copy answers from the same fragments the
highlight is drawn from. The per-part container this replaced built a region to
itself per text part, which is what stopped a drag at the paragraph it started
in; `MarkdownBody(selectable: true)` is worse still, a `SelectableText` per
element. The container delegate is held on the area's state rather than per
build: a streamed delta rebuilds the message every frame, and a delegate per
build would drop the selection under the drag that is making it.

The region is around all of `_rows` rather than inside `_bubble`, and that is
the whole point rather than a detail: `_rows` closes the bubble at every
reasoning part and every tool call, so a region per bubble would have stopped
the drag at the first tool label — which is most of the replies this app
makes. It also cost a `SelectableRegion` per bubble on every streamed delta,
since a message is one list item and rebuilds whole.

What that puts inside the region is the labels, which are not what the message
said, so each is wrapped in `SelectionContainer.disabled` — dragging past one
must not put "Thought for 12 seconds" on the clipboard. The `SelectableText` in
a label's drawer is on its own route, so nothing nests.

**Everything a copy of a selection is lives in
`packages/entoli_core/lib/view/selection/`**, behind interfaces, so the bubble
says only which markdown it drew. The pieces, in the order a copy passes through
them:

- `RichSelectionArea` owns the delegate (`RichSelectionDelegate`), Ctrl+C
  and the menu's Copy. The region's own copy writes plain text, so both ways
  in are taken over: Ctrl+C by an `Actions` above the `SelectionArea` (the
  region's copy action is overridable, and defers to it), and the menu's Copy
  by swapping that one item and doing after it what the framework's does.
  Both read the selection before anything is awaited, because the menu
  clears it.
- `SelectionReader` reads the selected fragments into a `CopiedDocument`:
  blocks of `CopiedText` runs, each with its marks and link, and
  `CopiedFormula`s. The selection API answers in plain text only, so it reads
  the drawn paragraphs themselves. The **spans** under a selected range say
  what was bold, italic, code or a link — the fragment type is private, so
  its paragraph is found by the transform both report and the text it
  indexes. A **placeholder** says where a formula sits. The **markdown** says
  what kind of block each paragraph was (`RenderedOutline`, keyed by the
  paragraph's words, a formula left out on both sides): a list item,
  a cell, a heading, a quote, which the spans cannot say, a list item and a
  paragraph being drawn alike. A block the app draws itself says what it is
  with a `CopiedBlockScope` — a code block, and which language it was fenced
  as — rather than being guessed at from its font.
- A `CopyFormat` writes the document. **`MarkdownCopyFormat` is the plain
  half**: an editor, a terminal or another markdown field gets the reply as
  it was written — heading marks, list markers, fences with their language,
  table pipes, quote marks, emphasis, code spans, links, and every formula as
  its TeX — rather than the words with the rest gone. **`HtmlCopyFormat` is
  the rich half**, so a word processor pastes headings, bold, lists and tables
  (styles inline, since it reads no stylesheet; a formula as a picture of
  itself, since none of them can typeset TeX — see below).
- `writeClipboard` is where it goes. Flutter cannot do this alone:
  `Clipboard.setData` sends one string to an embedder that writes it as
  `text/plain`, so it (`view/rich_clipboard.dart`) writes both through a
  channel, `agent_chat/clipboard`, answered by a few lines in each runner (GTK
  targets, `NSPasteboard`, `UIPasteboard`, `ClipData.newHtmlText`, `CF_HTML`); a
  runner that does not answer gets the plain text. The Apple runners write RTFD
  and RTF too, converted from the HTML by the system's own reader: Pages,
  TextEdit and Notes read those and not HTML, and without them pasted the plain
  half — which is markdown — as it stood. RTFD carries a formula's picture as an
  attachment, which RTF drops. The Apple halves sit in `MainFlutterWindow` and
  `AppDelegate` rather than files of their own.

What is not text contributes nothing — an image, and chrome wrapped in
`SelectionContainer.disabled` — and selection cannot cross messages, one area
per message as ever. An item picked up from the middle is its words, not an
item, since the bullet was not part of what was selected.

**A scroll inside the reply does not get a selection of its own.** A
`SingleChildScrollView` is a selection container, which made a code block —
and a display formula, which scrolls the same way — a block apart from the
selection crossing it: the scroll drew its highlight and handles, and what
it copied was its text alone. `SidewaysScroll` hands the registrar above it
straight through (`SelectionRegistrarScope`), so the lines inside register
with the message's container like any paragraph's.

**Inline code's background is translucent.** A paragraph paints its
selection highlight first and its text after, span backgrounds included, so
the opaque surface inline `code` sat on hid the highlight wherever it fell
(`inlineCodeStyle`).

**A formula is selected whole** (`SelectableFormula`): a drag that passes
most of the way over it picks it up and washes it in the selection colour.
Part of a formula is no TeX, and the glyphs are the maths library's own
drawing, not text a selection could take a range of. It follows the same two
rules as everything else: the plain half is the TeX as it was written,
delimiters and all, and the formatted half is **the formula as drawn** — a
PNG it draws of itself on copy (`FormulaDrawing`), from a repaint boundary of
its own so the highlight is not in it, at three times its size, and with the
theme's text colour recoloured black, since the page it lands on is white
whatever the app's theme. Only that colour: a `\textcolor` the TeX asked for
is what was meant, and pastes as it was drawn. Its TeX
is the picture's alt text. Drawing is asynchronous, so a copy reads the
selection on its first line and only then waits; `dragCopy` settles in real
rounds for the same reason.

A paragraph is matched to what registered for it by position and offsets,
not by its words: every `Text` registers through a container of its own,
which answers a formula as its TeX where the paragraph holds a one-character
placeholder — and `SelectableFormula` counts as one offset to match it.

The copy **button** is apart from all this: it renders the whole message's
markdown (`formattedHtmlOf`), escaping HTML the model wrote the way the
screen shows it, beside the formatted words (`formattedTextOf`); raw copy is
the markdown. Its formulas are the selection's pictures all the same
(`replyContentOf`, from every `SelectableFormula` the bubble drew), so a
formula pastes alike whichever way it was copied.

What can be done to a message is a row under it rather than a menu, uncovered by
hovering the message or, where there is no pointer to hover with, by touching
it. Left to right: which thread this is and the arrows between them, copy,
raw copy, delete, then Edit and Regenerate. **Copy takes the formatted text**
(`formattedTextOf`, in `packages/entoli_core/lib/model/formatted_text.dart`,
parsed with the same grammar the renderer reads, so the two cannot disagree
about what a fence is) — what a reader would paste into another document, with
its HTML beside it. A selection's plain half is markdown instead, since a range
is more often pasted where it was written; the button for that at message scale
is raw copy. **Raw copy (`<>`) takes the markdown**, every text part and no
thinking — the same rule a rewound session is seeded by — and the Edit field
reads that too, since editing the rendered text would not resend to what
produced it. Copy is offered only where something was said, since a message of
tool calls alone would copy nothing. The counter and the arrows are there only
where there is more than one thread — `1/1` and two dead arrows say nothing —
while delete is offered whatever the count, since deleting the last thread at a
point is the conversation being cut off there and is worth being able to do. The
arrows stop at either end rather than wrapping: one that comes back round to
where the reader started reads as having done nothing. Deleting asks first, and
the question says whether anything is left, because those are two different
things to be agreeing to.

The row keeps its height whether or not anything is in it, so the conversation
does not shift under the pointer the moment the icons appear. The reveal is a
`Listener` rather than a `GestureDetector`: a raw pointer listener sidesteps the
gesture arena, so one touch both starts a selection in the bubble and shows the
actions. It writes a `ValueNotifier` rather than calling `setState`, so
uncovering the icons does not rebuild the message's labels behind them. Under
the row sits `messageTime` for the message's `createdAt` — muted, always up, on
the message's own side — so a timestamp reads as time today, then a date, and
the year once it is no longer this one.
