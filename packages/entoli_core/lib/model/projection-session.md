# The session a turn runs against

See `projection.md` for the section index.

**`resume` is the one message a turn shows the model that nobody said.**
Carrying on an interrupted turn puts a user message in front of the model —
`continueTask`, the reason it is being asked
again — and nothing logs it, because nobody said it. Left in the session it made
a chat resumed in this process hold a message a reload could not rebuild, so
every later turn in that chat sent a prefix `conv.jsonl` disagreed with: exactly
the miss this all exists to remove, in the one place still capable of causing
one.

It is not part of the conversation, though. It says how to run *this* turn, which
makes it the same kind of thing as the system prompt — and the system prompt is
rewritten every turn rather than added to, for this reason. So `resume` takes it
back out when the turn ends, and the session is again what the log says. The
alternative was to write it down, as a part of the reply the projection re-reads;
that keeps more of the cache — the resumed span keeps its place, where dropping
the message shifts it and costs one reprocessing on the next turn — but it puts
a message nobody sent into the record of what was, to make a cache faster. The
log describes the conversation. This does not belong in it.

**A result is worded once too, by `_toolResultText`**, and that was the same bug
one layer down. The agent answered a call as the turn ran and the projection
worded that same result again out of the log, and for the file tools the two
said different things: `read` told the live model `File not found: notes.txt`
and told a reloaded one the JSON `observation` of a result with that in
`exceptionInfo`. Reading an empty file said `(empty file)` live and `(empty)`
from the log. Publishing an artifact told the live model how to update it and
told a reloaded one only that it existed. So any chat that had read or edited
anything — most of them — diverged the moment it was reopened, at every one of
those results.

Now a turn reports the `ToolResult` the conversation records and the projection
words it — the agent does not answer the model at all, so there is nothing to
hand a different value to. An `ask_user` still reads as the answers themselves
rather than as a command's outcome — it is the user talking — but only when it was answered:
one that failed has its reason in `exceptionInfo` and no answers, so it reads
like any other failure. That last part was wrong on both sides before, and
silently: the model was told nothing at all.

The directory a command left the shell in rides on the result the same way — a
`cwd` on the `ToolResult` and the user's `ShellRunPart` — and the projection is
what turns the change in it into the note a later command reads. It tracks the
directory across the turn's commands as it words them and notes a move once it
has been told where the shell is standing; the turn's opening move is un-noted,
the model having run the `cd` itself. Deriving it here rather than holding the
directory on the session is what keeps a reload wording what the live turn did:
both walk the same parts in the same order, so both word the same notes, and
the output stays what the command printed.

A call whose result never landed is answered anyway, since a provider that sees
a tool call with no result rejects the next turn — worded by what was called,
which is in `resuming.md`, under "Carrying on an interrupted turn".

Everything that puts messages in front of a model reaches for it. `_openTurn`,
for the turn being sent. `resetSession` on a rewind, which is what it replaced —
the old path wrote the kept messages out as prose and told the model "earlier in
this conversation", losing the thinking, the calls and the results. `sendPrompt`,
which fills a session that is empty: sessions live in memory for as long as the
app does, so a chat opened after a restart has none, and the model would have
been answering the next message having seen nothing of the chat. And
`resumeTurn`, which rebuilds one whether or not it is empty.

That is why `history` is a `sendPrompt` parameter rather than a call of its own.
A separate "give the backend the conversation" method is one a caller can
forget, and forgetting it is silent — the model answers fluently from nothing
rather than failing. Riding with the prompt, there is no order to get wrong. It
comes from the room rather than being read back off the store, since the
turn's own records are still on their way there.

What the projection restores is not free. `seed` collapsed any history into two
messages of prose; this puts back every response, every thinking block with its
signature, and every result verbatim, and the whole session is resent on every
model call of the turn. That is parity — a live session that actually ran those
steps holds exactly those messages — but it is what makes compaction, in
`projection-compaction.md`, the thing that bounds a long chat.

Reading the bytes back is the expensive half of that, and it is worth being
clear about which direction the parity was closed in. A live session has always
held its attachments as bytes, for every turn of the chat, for as long as the
app runs; it was the *rebuilt* session that named them and sent nothing. So this
did not make a running conversation more expensive — it made a reopened one cost
what the running one already cost, which is the side to land on, since the other
would take an image away from a model halfway through being asked about it. What
it does mean is that an image-heavy chat is re-encoded on every step of every
turn, and that compaction is what bounds it, exactly as with the text.
