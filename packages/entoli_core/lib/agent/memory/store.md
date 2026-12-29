# The store in detail

The detail behind "The store" in
`packages/entoli_core/lib/agent/memory/AGENTS.md` — where a project's memories
live, the shape of `memories.jsonl`, what `update` and `maintain` write, how
`TextSearch` scores a match and what the pin cap holds. Read it when changing
the store on disk or how a memory is written or scored.

## The store

`MemoryStore` keeps a project's memories in `<project>/memory/`, beside
`chats/` and `workspace/` but outside both, and the outside is the point: the
file tools resolve their paths inside the workspaces and cannot escape
(`safeRelativePath`), so the only structured way into a memory is the memory
tools. Nothing stops a `bash` command from reaching the directory by path —
the approval regime is the answer to that, not the layout — but a model whose
everyday reach is the file tools reads and writes memories by being asked to,
rather than by finding them.

`memories.jsonl` is an append-only log of memory records, tombstone records
and pin records, one per line: the last record for an id stands, a tombstone
after a memory removes it, the last pin or unpin for an id stands, and the
first line that will not parse ends the read — appends are ordered, so a torn
line is the one a kill landed in, the same bargain `conv.jsonl` makes.
A `consolidated` file beside it is a stamp,
not a log: when the last consolidation pass ran, written through a rename,
and a stamp that will not parse reads as never.

`update` replaces a memory's text by appending a record with the same id, and
writes nothing for an id that is not live (the tool says so), and
`maintain` is the batch shape the model reports in — drops, replacements and
new ones, an op on a missing id ignored, a replacement of a missing id
landing as a new memory rather than a record with a made-up id, so a model
that misremembers a name costs nothing. It reads the batch whole before it
writes, because a model shown the store answers with the store — every kept
memory back as a new one, an id both spent and rewritten, which is how one
store grew four copies of the same note. A new memory whose words
(`sameFact`: lowercased, punctuation and spacing gone) match a kept one lands
as nothing, and takes back a spend of that one in the same batch, so the fact
keeps its id; a replacement of an id the batch spends is dropped rather than
bringing it back; and a replacement to the text already there writes nothing.
A rewording is not caught, and is the consolidation pass's to merge. A
memory's `chat` is its provenance:
the chat that wrote it, or null where the user typed it in the memories page,
which is the line the memories page's "added by you" reads.

**Searching** is `TextSearch` (`text_search.dart`), which the skills share. Words
are compared without case or accents. A word finds its other endings, for less
the more of it differs, and a word nothing holds is taken for a typo of one
within a mistake in four letters. Only such a word is: one spelled right never
finds its lookalikes. Each match is worth more the fewer items the word finds.
There is no index on disk, a few hundred short texts being read faster than one
is kept right.

The store asks it two ways. `search` is for somebody looking, the model's tool
or the memories page: the closest `recallLimit` (5), less those far behind the
best. `recall` is for a turn's prompt, which asks nothing of the store, so a
memory has to clear `recallMinShare` whatever the others score: about one word
that only it holds. `renderRecall` caps what the turn actually reads: 400
characters per memory, 2000 for the block.

A pinned memory is the user's "this is in every turn": it is carried in full
at most `pinnedLimit` (4), the newest standing where the limit is reached,
and the pin's cap is the prompt's rather than the store's — a store that
grows past it keeps the pins.
