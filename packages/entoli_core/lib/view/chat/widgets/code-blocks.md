# Code blocks

See `AGENTS.md` for the section index.

## Code blocks

A fenced block is `code_block.dart`'s: a bar naming what it was fenced as with a
button that copies it, and the code highlighted underneath, scrolling sideways
rather than wrapping — a wrapped line is no longer the code that was written.

It is a `MarkdownElementBuilder` for `pre` rather than
`MarkdownBody.syntaxHighlighter`, which is handed the code and nothing else. The
language is not in the code: the parser puts the fence's info string on the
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
against 56 KB for these — measured, both. A fence naming anything else is drawn
plain, which is what every fence did before this existed, so the cost of an
omission is the behaviour it replaces and nothing worse. That is also the answer
for a grammar that throws or breaks off part-way: the partial render would be
*less* code than was written, and half a command is worse than an uncoloured
whole one. The registered names are the `grammars` map in
`packages/entoli_core/lib/view/code_grammars.dart`, and both the highlighter and
the cache are in `code_highlighter.dart`.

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
bubble keep: a drag across the reply copies the rendered text, and the language
name is not something the model said. Its copy button is `ActionIcon` and
reports through `copyToClipboard`, which is the same button and the same snack
bar the row under a message uses — the other idiom, an icon that turns into a
tick for a second, is a second answer to one event and a timer for this widget
to own.

`codeblockDecoration` is the **only** thing the style sheet still decides about
a `pre`. Registering a builder for it makes the package's own `visitText` arm
unreachable, and `codeblockPadding` is read nowhere else, so setting it would be
configuring a path that no longer runs. The font is the exception in the other
direction: the sheet's inline `code` and the block are both built on `_codeFont`
(`code_style.dart`), so the bundled face reaches the two of them rather than
one.
