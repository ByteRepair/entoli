# Making a reply speakable

`speakable`, `SpeakableText` and `SentenceSplitter` are in
`packages/entoli_core/lib/model/speech_text.dart`, and what speaks what they
return is "Hearing and speaking" in `AGENTS.md`.

`speakable` is what makes a reply worth hearing: markdown is written to be
looked at, so a heading read verbatim is a run of hashes and a bold word is a
word between asterisks. **Fenced code is dropped whole** rather than flattened —
a command read out character by character is unusable to listen to and unusable
to type from, and the conversation is still on screen for anyone who wants it.
`SentenceSplitter` is fed the whole reply each time rather than the delta, which
is what the controller has; it refuses to split on `3.14`, `main.dart` and
`e.g.`, and breaks a run-on paragraph at a comma rather than hold up the first
sound the user hears.

`SpeakableText` is the same bargain a second time: fed the whole reply, keeping
what it has already worked out. Stripping is eight passes over each line, the
transcript is redrawn on every flush of a turn, and the speech path looks four
times a second, so re-stripping the whole reply each time costs more the longer
it gets — the same growth the splitter is fed the whole text to avoid paying
twice. What makes it possible is that a reply only ever grows, so every line
before the last break is settled; only the line still being written is stripped
again, and its fence is not counted, since an opening fence is not open until
the line it is on ends. Both readers of a streaming reply use it, and it is
`speakable` that they still agree with.

**Settled lines are kept joined, not kept in a list**, and the `\n{3,}` collapse
is done as they arrive — a run of three newlines is two blank lines in a row,
which is a thing to notice on arrival rather than to scan the whole reply for
afterwards. Without both, a look still cost a join of every line and a regex
pass over all of it, which is the same growth one step quieter. The same reply
asked for twice is answered from the last answer, since a turn changes far more
than its text and the transcript is redrawn for all of it.

**The line still being written is trimmed rather than stripped where no rule
can reach it**, which is what settling cannot do anything about: nothing settles
until a line break arrives, so a reply written as one unbroken paragraph was
stripped whole on every look. The eleven patterns are two kinds. Six are
anchored to the start of a line — the fence, the rule, the bullet, the quote,
the heading, the table's own row, and the pipe handling with them — so they read
only how the line *starts*, which is fixed as soon as it has a character that is
not a space. The other five need one of ``* _ ~ ` [ <`` or `|` to fire at all.
A line with neither is one all eight passes are about to hand back unchanged,
so it is handed back unchanged. The markup is looked for once per character
rather than once per look, since it only ever arrives: a line that has any has
it for good, and falls back to being stripped for the rest of its length, which
is where every line was before this.

Measured over three hundred looks, microseconds per look, incremental against
whole: one paragraph, 6 against 234 at 4,000 characters, 24 against 928 at
16,000, 92 against 3,694 at 64,000; line-broken, 4 against 244, 10 against 973,
52 against 3,855. What is left growing is the copy of the answer, which is
what the answer is.

**Settling inside a line is the other answer and is not worth its price.** A
split point has to be outside every construct, and a sentence end is not one:
`. ` falls inside `[Fig. 3](x)` and `*One. Two*` as readily as a space does, and
the anchored rules re-fire on the tail, so `Words here. - not a bullet.` loses
its dash. Of thirteen splits at a `. `, eight change what is said. Making it
sound means a second, hand-written account of what those five patterns match,
kept in agreement with them forever — where the guard above is a set of seven
characters, and is wrong only in the direction of doing the work anyway.

It is tested against `speakable` at *every* length a reply passes through, which
is the only assertion that means anything about a thing whose whole job is to
agree with something else — and that is what carries the collapse being moved
out of the regex, since every run length has to agree at every prefix.
