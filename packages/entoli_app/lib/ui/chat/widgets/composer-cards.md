# A card in the composer

How the composer's field holds a quote — or any embed — as one character, lays
it out, and brings it back from the sent message. The reply that makes one is
"Replying to a passage" in `AGENTS.md` beside this file.

**A card is one character of the field.** The encoding is the core's,
`EmbedText` (`packages/entoli_app/lib/app/embed_text.dart`), which knows an
embed only as its markdown and whether it is a block; `ComposerController` is
the Flutter field over it, handing each `ComposerEmbed` a private-use code point
and drawing it as a `WidgetSpan`, so the composer is still one `TextField` and
everything it does — the `/` and `@` menus, the shortcuts, paste, undo, the
keyboard and its IME — carries on across a card without being told about one:
the caret steps over it, Backspace deletes it, undo brings it back. A column of
fields and cards was the other design, and every one of those would have had to
be taught to cross a seam. Its `text` holds the characters; its `message` is
what is sent, each embed written out, and is what everything asking what the
user is saying reads. `message =` is the inverse — a paragraph a reader claims
comes back as its card — so a message taken back returns as it was composed. A
new kind of thing in a message is a subclass of `ComposerEmbed` and, if it
should come back, a reader.

Quotes are added at the end with the caret put under them, so what is typed
next answers the last; with nothing typed between, they stack a blank line
apart, a line left to answer the one above later. **Reply focuses the field**
— the one thing that asks the composer for its focus, since choosing it is
asking to write — because a caret left wherever it last was, or put down by a
click, lands beside the card: a card is most of the field. A card is laid out
as wide as its line, so what is typed beside one wraps under it, and `message`
sets a block apart with a blank line however the field had it.

**Reply types a real line break under the card**, and while nothing is typed
on that last line the field draws the break as an invisible word joiner
instead: an empty last line is laid out as tall as the line above it, the
card's. Why a joiner and not a spacer is on `ComposerController._lineUnder`.
A field's lines are held to
the text's height unless it is given a strut that is not forced, so the
composer gives one while it holds a card — and two more lines of height for
each, rather than scrolling the cards away under the line being typed.
