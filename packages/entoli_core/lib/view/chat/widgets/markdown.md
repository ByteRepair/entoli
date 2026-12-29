# How a reply is set

See `AGENTS.md` for the section index.

## How a reply is set

**Markdown anywhere is `MarkdownText`** (`markdown_text.dart`) — a reply, a
skill, a README, a workspace file, a trigger's prompt, the privacy policy. It
is the one place a `MarkdownBody` is built, and it carries everything that makes
markdown look like the app's: the style sheet below, built once per theme rather
than per build (a new sheet re-parses the whole document); the code-block and
formula builders; `ReplyMarkdown` (`model/reply_markdown.dart`), the grammar the
copy reads; and the bullets, drawn as chrome a drag does not pick up, numbered
on a numbered list. A page that built its own `MarkdownBody` got some of that
and not the rest — the skill pages had no code-block bar, and every page but one
re-parsed on each rebuild.

`replyStyleSheet` (`reply_style.dart`) is the whole of the look, and it starts
from `MarkdownStyleSheet.fromTheme` because most of what that answers is right.
What gets overridden is where the defaults were written for a document rather
than a chat, or where they read a Material 2 field that M3 leaves null.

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

**Code is set in a bundled face**, and
`packages/entoli_core/lib/view/fonts.dart` is the whole of what Dart knows about
it. `monospace` is an alias the platform resolves, so the same reply was Roboto
Mono on one Android, Droid Sans Mono on another and DejaVu on this desktop — and
the five things this app shows verbatim (code, a tool's command and its output,
a chat id, a config value) are shown that way precisely because their characters
line up. Roboto Mono is the mono companion to the face Material already uses.

`monoFamily` and `registerBundledFontLicences` are in a file of their own rather
than in `packages/entoli_core/lib/view/theme.dart`, which owns the palette and
could not read an asset if it wanted to. Five facts have to move together — the
`family` and the two `.ttf`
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
