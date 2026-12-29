# The reply, and the scrolling list

What a reply is set as and the list that scrolls the conversation: the
markdown style sheet, the formula and code-block renderers, `ConversationView`
and the chapter rail. Drawn by the widgets in this directory.

## How a reply is set

**Markdown anywhere is `MarkdownText`** — a reply, a skill, a README, a
workspace file, a trigger's prompt, the privacy policy. It is the one place a
`MarkdownBody` is built, and it carries everything that makes markdown look
like the app's: the style sheet below, built once per theme rather than per
build (a new sheet re-parses the whole document); the code-block and formula
builders; `replyExtensionSet`, the grammar the copy reads; and the bullets,
drawn as chrome a drag does not pick up, numbered on a numbered list. A page
that built its own `MarkdownBody` got some of that and not the rest — the skill
pages had no code-block bar, and every page but one re-parsed on each rebuild.

`replyStyleSheet` is the whole of the look, and it starts from
`MarkdownStyleSheet.fromTheme` because most of what that answers is right. What
gets overridden is where the defaults were written for a document rather than a
chat, or where they read a Material 2 field that M3 leaves null.

The null-reading ones are bugs rather than taste. Inline `code` asks for
`cardTheme.color`, which is null here, so a `` `word` `` in a sentence was that
word in another face and nothing else. It sits on a surface now. A
`backgroundColor` paints tight to the glyphs with no room either side, which is
not as good as the padded container a block gets — but a block is one thing on a
line of its own, while inline code has to wrap with the sentence, and a
`WidgetSpan` cannot break across lines.

The document-shaped ones are the headings and the rule. `fromTheme` gives h1
`headlineSmall` and h4 down `bodyLarge`, which is body size carrying no weight,
so the bottom three levels did not read as headings at all; they now step 21,
18, 16 and then sit at the body size with weight to tell them apart. Every level
is given room **above** and none below, since a heading belongs to the paragraph
it introduces — the default is `EdgeInsets.zero` everywhere, which put a heading
against the paragraph before it. And a horizontal rule was five pixels of
`dividerColor`, which is a slab across the page rather than a rule.

A quote is a bar and nothing else: `outlineVariant` down its left, its text a
tone quieter than the reply's. `fromTheme` filled it and rounded it, and the box
shrank to its own text, so every quote was a slab of a different width, the bar
cut off at the corners, and a nested quote a box inside a box. The composer's
quote card keeps its fill, being a thing to remove rather than a passage read.

Prose is set looser than Material's 1.43, since a reply is read as prose in a
column where the line you want next is the one below. That goes to `p`,
`listBullet`, `blockquote` and `tableBody` rather than to `p` alone — the rule
is about the reply, not about the `<p>` element, and `fromTheme` hands all four
the same plain `bodyMedium`. A list is the shape a reply most often takes.

**Code is set in a bundled face**, and `view/fonts.dart` is the whole of what
Dart knows about it. `monospace` is an alias the platform resolves, so the same
reply was Roboto Mono on one Android, Droid Sans Mono on another and DejaVu on
this desktop — and the five things
this app shows verbatim (code, a tool's command and its output, a chat id, a
config value) are shown that way precisely because their characters line up.
Roboto Mono is the mono companion to the face Material already uses.

`monoFamily` and `registerBundledFontLicences` are in a file of their own rather
than in `view/theme.dart`, which owns the palette and could not read an asset if
it wanted to. Five facts have to move together — the `family` and the two `.ttf`
entries in the core's pubspec `fonts:` block, the `OFL.txt` asset, and those two
— so they are one file and one section here rather than scattered by proximity.

**Both faces are subset to Latin.** Text fonts are not tree-shaken the way icon
fonts are, so the full files shipped 876 codepoints of which nearly half were
Cyrillic, Greek and Latin-Extended, 148 KB gzipped. Subset it is 58 KB. Anything
outside the subset falls back to a system face, which is what already happened
to arrows and box-drawing: Roboto Mono has never had them. Regenerating, which
nothing automates:

```sh
uv tool run --from fonttools pyftsubset RobotoMono-Regular.ttf \
  --output-file=packages/entoli_core/assets/fonts/RobotoMono-Regular.ttf --layout-features='*' \
  --name-IDs='*' \
  --unicodes="U+0000-00FF,U+0131,U+0152-0153,U+02BB-02BC,U+02C6,U+02DA,U+02DC,\
U+2000-206F,U+2070-209F,U+20A0-20BF,U+2100-214F,U+2190-21FF,U+2200-22FF,\
U+2500-257F,U+2580-259F,U+25A0-25FF,U+2713-2717,U+FFFD"
```

`--name-IDs='*'` is not decoration: it keeps the copyright and licence records
in the file, which is half of what the OFL asks for. The other half is
`packages/entoli_core/assets/fonts/OFL.txt`, an asset rather than only a file in
the repo, read into `LicenseRegistry` lazily — so the licence page under About
has it, which is what reads that registry. Bold is bundled beside regular
because inline code inherits the weight of what holds it, and a heading with a
`` `name` `` in it is a shape this app's replies take constantly.

## Formulas

TeX is drawn wherever `MarkdownText` is, by `flutter_math_fork` — KaTeX's layout
in pure Dart, its fonts bundled, nothing native. `$…$` and `\(…\)` set a formula
in the sentence; `$$…$$` and `\[…\]` set it on a line of its own, centred and
scrolling sideways when wider than the column, as a code block does.

The delimiters are read in `model/math_syntax.dart`, as markdown syntaxes
rather than a pass over the finished text, so nothing inside a formula is
taken for markdown first: `a_b_c` is not italics, and a line of a multi-line
formula starting `- ` is not a list. The block rule is there for that last
case. A `$` is maths only by Pandoc's rule — a non-space after the opening one,
a non-space before the closing one, no digit after it — which is what keeps
"$5 and $10" prose. The copy parses with the same syntaxes, so a formula
copies as the TeX it was written as, delimiters and all.

An inline formula is a `Text.rich` holding one `WidgetSpan`, because the
builder merges a `Text`'s spans into the paragraph and lays any other widget
beside it in a `Wrap`, which breaks the line around it. TeX the parser refuses
is shown as it was written. A formula is selected whole and copies as its
TeX; see "Selecting a reply, and copying it" in
`packages/entoli_core/lib/view/chat/selection.md`.

The renderer and the copy read one grammar, `replyExtensionSet`, beside
`parseReply` in `model/formatted_text.dart`. Parsed TeX is kept the way a code
block's spans are, and for the same re-parse on every frame of a cross-fade —
keyed on the TeX, since the tree carries no style, so a theme change keeps every
entry. **But a tree is drawn in one place at a time**: `flutter_math_fork` keeps
the widget it built on each node, an equation row's with a `GlobalKey` in it, so
one tree drawn twice fails layout and blanks the whole chat — which v7.3.0 did
to any chat with the same formula twice. So the trees are each `MarkdownText`'s
own (`MathBuilders`), never shared with another reply, and one per occurrence:
the second `$x$` is the second tree for `x`, counted from the first again at
every build. A wide display formula scrolls in `SidewaysScroll`, the code
block's own scroller, scrollbar and all.

## Code blocks

A fenced block is `code_block.dart`'s: a bar naming what it was fenced as with
a button that copies it, and the code highlighted underneath, scrolling
sideways rather than wrapping — a wrapped line is no longer the code that was
written.

It is a `MarkdownElementBuilder` for `pre` rather than
`MarkdownBody.syntaxHighlighter`, which is handed the code and nothing else.
The language is not in the code: the parser puts the fence's info string on the
`code` element inside the `pre` as `language-<name>`, so only something holding
the element can read it. The copy button needs somewhere of its own to sit
besides.

Highlighting happens **while the markdown is parsed**, not while the block is
drawn. `MarkdownBody` builds its widgets once per `data` or style sheet change
and keeps them, so a builder that returns a finished `TextSpan` runs a grammar
once per parse, where a `CodeBlock` that highlighted in `build` would run one
per scroll frame.

That is not once per block, though, which is why the spans are also **kept**.
A parse happens whenever the style sheet changes, and a palette change lerps
`ThemeData` across every frame of a cross-fade — so switching to dark re-runs
every grammar on screen a dozen times over, and scrolling a block out of the
list and back rebuilds it from nothing. The cache is keyed on the code, the
language, the style and the brightness, and bounded at sixteen entries evicted
oldest-first: what it holds is the text of every block in it, so one that grew
with the conversation would be a second copy of the chat in a process that
already has one.

`CodeBlock.span` is optional, and omitting it is how a caller says there is
nothing to highlight — a `!` command's output is not a language, and guessing
one would colour a stack trace as though it were. The block then asks the same
cache, so it gets the plain span *and* gets it back identical on every rebuild,
which is what a caller assembling its own per frame would have thrown away.

`re_highlight` is highlight.js's grammars and themes in pure Dart, which is the
whole reason it is the one here: the alternative with the more recent commits,
`syntax_highlight`, pulls `super_clipboard` and so a Rust toolchain into the
build of an app whose claim is that there is nothing to install.
**Thirty-one grammars are registered rather than all 197.** A grammar is data
and nothing tree-shakes an unnamed one, so all of them cost 359 KB gzipped
against 56 KB for these — measured, both. A fence naming
anything else is drawn plain, which is what every fence did before this
existed, so the cost of an omission is the behaviour it replaces and nothing
worse. That is also the answer for a grammar that throws or breaks off
part-way: the partial render would be *less* code than was written, and half a
command is worse than an uncoloured whole one.

The token colours are github and github-dark, picked by the palette. What is
dropped from each is its `root` entry — the one thing in a highlight theme that
is not a token colour. The surface comes from the app's own scheme instead, so
a block belongs to the page it is on rather than to highlight.js, and dark mode
does not have to be told about it twice. `codeblockDecoration` is where that
surface goes rather than the block itself, because `pre` is wrapped in the
style sheet's decoration whether or not a builder drew what is inside; the
default is `cardColor`, which M3 resolves to `colorScheme.surface`, and a code
block the colour of the page is why this was worth doing at all.

The bar is `SelectionContainer.disabled`, the same rule the labels above the
bubble keep: a drag across the reply copies the rendered text, and the
language name is not something the model said. Its copy button is `ActionIcon`
and reports through `copyToClipboard`, which is the same button and the same
snack bar the row under a message uses — the other idiom, an icon that turns
into a tick for a second, is a second answer to one event and a timer for this
widget to own.

`codeblockDecoration` is the **only** thing the style sheet still decides about
a `pre`. Registering a builder for it makes the package's own `visitText` arm
unreachable, and `codeblockPadding` is read nowhere else, so setting it would
be configuring a path that no longer runs. The font is the exception in the
other direction: the sheet's inline `code` and the block are both built on
`codeFont`, so the bundled face reaches the two of them rather than one.

## The scrolling list

**The scrolling list is `ConversationView`** (`widgets/conversation_view.dart`):
the list, the rail, the glides, jump to latest and the turn's follow, below.
It reads the chat's view state from the host (`TranscriptHost.view`, which in
the app picks the mirror's controller for a mirrored chat) and is handed how
to draw a message and what sits under it — the composer here, nothing in the
shared-chat viewer — so both draw one conversation and neither keeps a copy
of the scrolling. A link tapped in model-written markdown opens through
`linkOpenerProvider` (`openMarkdownLink`), which both hosts bind.
Sending calls its `follow()`.

**The chapter rail** (`ChapterRail`) is a tick per prompt in the margin right of
the column, the one being read picked out, the first line of each on hover. It
is laid over the margin rather than beside the column, so the column stays
centred whether it is there or not, and it is drawn only where the margin has
room for it — `ReadableColumn`'s `side` — from the first prompt on: a lone tick
still says where the conversation starts. Where there is no room it is in an
`EdgeDrawer`, a strip swiped in from the right edge, or brought by the chat
page's Chapters button, that stays while its ticks
are pressed, each saying its prompt's first line as a hover would; a press there
waits to be told from the swipe that closes it. A command the user ran is a
chapter as well, its tooltip the `!` line as typed, since it is something they did there. A
chapter is a prompt and the turn under it, so a branch anywhere in that turn —
an edit at the prompt, a regenerate under it — puts a fork beside its tick
(`chaptersOf`, off `Chat.branches`). A steer is a chapter too, with a tick of
its own: it is something the user said, and a long steered turn would otherwise
be one tick with every steer in it. It has no row of its own — it is a part of
the reply — so a `Chapter` carries the `row` it is in as well as its `id`, and
going to one goes to the reply's row and then to the steer's bubble, keyed
through `MessageBubble.steerKey`. What it draws is fed from the chat's view
state, not assigned while the page builds: a `listenManual` with
`fireImmediately` hands it the chat as loaded, then every change — a turn, a
deletion, a thread switched — and restarts when the chat changes, since
`ConversationView` is not keyed per chat and its state outlives a switch. The
tooltip is the prompt's first line, cut at fifty characters. **A press selects,
not a tap**, and so does every move while pressed, so dragging a mouse or a
finger along the rail scrubs the conversation prompt by prompt; a scrub jumps
where a press glides. That is one `Listener` over the whole rail finding the
tick by height, not a handler per tick — a pointer stays with what it went down
on, so a tick's own handler never hears the drag reach the next. The rail does
not scroll, since a drag on it is a scrub; its ticks close up instead when there
are more than fit. Which one is being read is the last prompt at or above the
top of the view, read after the frame rather than in the scroll listener: a jump
reports before the list has laid out the rows it moved to. Going to one detaches
the turn's follow, since no gesture said so.

**The list is a `SuperListView`** (`super_sliver_list`), not a `ListView`. A
`ListView` sizes itself from the rows on screen, so its extent changed with
every row scrolled in: the scrollbar thumb resized and jittered, and the
offset corrections near the top showed as jumps. The `ListController` keeps an
extent per row, measured once a row is laid out, and `_MeasureAll` measures
every row up front, a frame's budget at a time, for conversations short enough
that it matters. Going to an unbuilt prompt used to jump to a one-height-per-row
guess and animate from there, which could land below the view and run back up;
`_glideTo` instead lerps from where the view is to the sum of the extents above
the row, read again on every tick as rows are measured on the way, and lands
with `jumpToItem`. One `AnimationController` drives every glide, so a second
press takes over the first, and a pointer down or wheel on the list stops it. A
row laid out at a height other than the one measured for it moves the view
under the glide, and the glide carries that move rather than undoing it on the
next tick. Landing on a steer whose bubble is built goes straight to it: going
by the reply's row first showed the reply's top for a frame. A glide's aim is
read afresh on every tick, and an aim that comes to rest on something else —
a find's row becoming its occurrence once the list has built the row — changes
course from where the view is over a leg of its own, so the move bends onto
the occurrence rather than stopping at the row's top and starting a second
one. The clock is unbounded and counts the seconds the move has run, so a leg
is given the time its own distance wants: the first eases in and out, one
taking over mid-move adds its own time to the same run and eases out from the
speed the view already has, rather than spending what was left of the first
leg's and snapping the rest of the way.

A chat opens at its latest message. `_settleAtBottom` jumps and then jumps
again until the extent stops moving: a builder lays out only what shows, so the
extent any one frame reports is an estimate and a single jump lands short of the
end. A hand on the list ends the settle, and so does a step the reader asked
for (`_moves`): a settle still going after a find jumped to the end every frame
and the match never came into view. **Jump to latest goes through it too**,
after its glide — the extent it read when the button was pressed was that same
estimate, so on its own the
button left the reader a little above the last message, by an amount that
depended on how tall the messages happened to be. Not
`reverse: true`, which would land at the end exactly and for free — in a
reversed viewport the offsets of older messages shift as the newest one grows,
so a reader scrolled up during a turn would watch the text move.

A turn follows itself only while the reader has not scrolled away from it —
`ScrollFollow` (see `packages/entoli_core/lib/view/widgets/AGENTS.md`), not a
position test. The old
test was per tick: every delta arriving while the reader dragged back through
a turn pulled the view down again, so a scroll up inside `_slack` snapped
back more often than it stayed. Now any gesture toward the older messages
detaches — however small, however near the end it stops — and reaching the
end again by any means attaches. Outside the follow the list is left alone —
the offsets of earlier messages do not move as the last one grows, so reading
back through a turn is undisturbed — and a button appears to go back down.
Its own `_slack` decides only the button: it turns up once the view is past
200px off the end. Both edges are `ValueNotifier`s, since a `setState`
mid-drag would rebuild every visible bubble to swap a title or a button.

Sending attaches, wherever the reader had scrolled to: what they said is the
latest. The viewport shrinking — the keyboard coming up — keeps a following
list at its end rather than leaving the end under the keys. And a touch drag
toward the older messages drops focus, which takes a soft keyboard down
(`KeyboardDismissOnScrollBack`); a wheel or a trackpad does not, so a
desktop's composer keeps its caret. The new-chat screen has no list to drag,
and iOS's keyboard no key to hide it, so a touch tap or a swipe down in its
empty space does the same (`KeyboardDismissOnTouch`).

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
