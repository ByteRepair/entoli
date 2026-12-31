# A find's highlight

The detail behind "A find's highlight" in `AGENTS.md` — `FindHighlight`, what
it skips, the rects it keeps and how a step lands on an occurrence. Read it
when changing how find paints or lands.

## A find's highlight

**A find's matches are painted behind the words that were said.**
`FindHighlight` (`find_highlight.dart`) is a `RenderProxyBox` over a bubble's
said text: it walks the descendant `RenderParagraph`s and matches what they draw
rather than the markdown source, painting rounded rects before `super.paint` so
the text stays on top. The boxes are measured again only when the query, the
picked ordinal or a layout moves; a repaint alone draws the ones measured last.
Every occurrence is `primary` at 0.16,
the picked one at 0.38. The count and the step are `findInChat`'s, off the chat
(`ChatFind` on the page), while the emphasis is found again here, where the
words actually landed: a bubble is told its picked ordinal and counts its own
occurrences in paint order. `MessageBubble` and `findInChat` both take a bubble's number from the block
itself, which `MessageLayout` assigns (`BubbleBlock.number`; a steer is a
`BubbleBlock` with a heading over it), so a match's bubble number and the
bubble it is painted in cannot disagree. `FindExcluded` marks the chrome inside a bubble that
must not be searched — the bullets and a code block's bar, the two things
already `SelectionContainer.disabled` — and a formula is skipped, its paragraph
being TeX's placeholder rather than what it reads as. The rects last measured
are kept: `highlightRects`, and `activeRect` in global coordinates, which
is how the view lands on an occurrence taller than the viewport. `activeRect`
measures off the layout when the paint that would have has not run: a row in
the list's cache area is laid out and placed without being drawn, and its
words are already where they belong — and it answers null where a box under it
is still waiting on a layout, which only a debug build can tell (Flutter's
`debugNeedsLayout` is false in a release one; `hasSize` holds in either). A
step within the message already on screen goes through `revealHighlight`,
which scrolls the occurrence about a third of the way down where it is off
screen or too low to read, and stops the glide it found in flight. A step that
waits on the frame to lay out — a find's first aim, a step within the screen,
a landing's follow-up, a retry at a row still building — is dropped where the
reader has moved on in the meantime, which `_moves` counts.
`revealMessage(highlight:)` does the same, but from anywhere in the
conversation: the move is aimed at the occurrence, or at the reply's row until
the row is built and the occurrence can be measured, and it stops where the
occurrence reads — one move, never the reply's top first and the words after.
