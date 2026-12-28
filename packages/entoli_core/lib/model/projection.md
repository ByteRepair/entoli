# The projection

See `AGENTS.md` for the section index.

## The projection

`replay` reads the log for the UI; `projectionOf` reads it for a provider, and
the two are what the log exists to make possible. A domain `Message` is a whole
turn and a turn is several provider responses — think, call a tool, look at the
result, think again — so it splits one assistant message back into one
`LlmMessage` per response, each followed by the `tool` messages answering its
calls. Handing a response's thinking back with a later response's tool calls is
rejected, so the split has to be right. Named `projectionOf` rather than
`project`, which everywhere else here is the directory a chat lives in.

That is what `responseId` is for. `BuiltinAgent` names each step before it runs
and emits `ResponseStart`; every part the turn writes while it is set
carries it, so the grouping is read out of the log rather than guessed from the
order parts happen to be in. A part naming no response — a result, an error —
belongs to the response before it.

`ReasoningPart.signature` is Anthropic's and exists only for it: with thinking
enabled it rejects a tool-use turn whose thinking comes back unsigned. Nothing
else reads the field, so it goes when `AnthropicClient` stops needing one. It is
`AnthropicClient` that decides when: the signature arrives while the thinking
block is still open, and it is yielded there as `LlmReasoningSignature` rather
than waiting for the completion, so the block is closed already holding it
instead of being written to the log a second time.

**Nothing else words a conversation for a model.** What the model is shown of a
user's message is not what the user typed: it carries the moment it was sent,
the one that opens a conversation is dressed as a task (upstream's instance
template), a `/skill` is expanded to its body, and a file part comes back as
the bytes it names. `BuiltinAgent` used to word the turn it was about to run
while the projection worded that same turn read back out of the log, and for a
long time the two disagreed — the log holding only what was typed. So a chat
reopened after a restart, and every regenerate, sent text that was not what had
been sent before. Nothing was visibly wrong, which is why it lasted: the model
answers either version. What it cost was the on-device KV cache, where a prefix
that differs by one line is a prefix that misses, so reopening a long chat
reprocessed the whole history — the exact wait that cache exists to remove.

**The fix was not to make the two agree.** `_openTurn` projects the message it
is about to log, so the session a turn runs against is filled by the function
that would rebuild it, and "what the model is holding" and "what a reload would
build" are one expression rather than two kept level by hand. It is why
`sendPrompt` takes a `Message` rather than a text, a date and a list of
attachments: the pieces travelling separately is what let them be assembled two
ways.

**The room's mail is worded per viewer too.** A say the user addressed to a
member is, in every other participant's session, a user-role message naming
who it was for (`addressedUserTurnText`, off `Message.addressees` — the
room's own routing record, stamped at dispatch) —
the way a peer reply names who wrote it; a model cannot be asked to read a
sigil in someone else's prose and know whose mail it is. What the addressee
reads is verbatim, and the task dress (`_firstTask`) is the message that
opened the *viewer's* work — the first own mail — which in a direct chat is
the conversation's opener, so the rule reduces there to today's bytes.
A peer reply is worded the same way off its own stamped addressees —
"addressed to you", or "addressed to @x (not to you)" — so a handoff to
someone else does not read as work for the viewer; a reply naming nobody
words as a plain reply. Only user messages are mail
for the dress: `addressedTo` is false for a reply.

**The app's own notice is not mail.** A `<system-notification>` the app logged
(`isNotice`) — a user-role one that opened a turn, or a system-role note an
opener carried — words as what the app said (`noticeTurnText`: the tagged
text with its moment): never dressed as the task, never counted as the
viewer's first mail, and read only by the participant its addressees name,
or by everyone where it names nobody. It is how a reminder written between
turns reaches the next turn without looking like the user asked for it.

**A compaction keeps the user's own recent words, and may elide old results.**
Where a marker summarizes the span before its boundary, the projection keeps
the viewer's own recent messages word for word above the summary turn
(`userTailTokens`): whole messages, newest first while they fit, worded as
they were said. The task dress belongs to the conversation's first own message
rather than to the first one the walk meets, which is what lets a message kept
above a summary word the same in a live session and in a reload. The other way
round, `ToolResultElision` drops the text of the old tool results from the
request alone — the log and the session keep every one of them.

## One accumulation

Wording a turn once was half of it. A turn was still *built up* twice — the
agent appending `LlmMessage`s to the session as it went, the recorder
accumulating `MessagePart`s that became `conv.jsonl` — and every divergence
found so far was one of the two having drifted from the other. That is a kind of
bug that regenerates: fix the wording and the next feature adds a new place to
forget.

So the agent no longer accumulates. It emits events, as it always did, and
`_recorded` puts every one of them through a `TurnRecorder.parts()` on its way
out — the same class, the same `handle`, that a room's `Turn` uses to write the
log. What the session sends is then a function of those parts:

    scaffolding + prefix + projectionOf(the turn's parts so far)

`_sayWhatWasSaid` rebuilds the last term after every step and once when the turn
ends, through `BuiltinSession.replaceTurn`, which is the only thing that writes
to a session while a turn runs. `_answer` and `_answerRun` are gone; so is
`session.messages.add(completion.message)`. A tool result reaches the model
because it was reported, not because it was also appended.

**This is what makes parity structural rather than tested.** `AgentEvent` and
`MessagePart` are both sealed, and the switches over them — `TurnRecorder.handle`
and `_inResponse`, and the projection's `_assistant` and `_responseIdOf` —
enumerate every member with no default. Add a chat
feature and the compiler stops in the places that decide what it means to the
model, and deciding once gives the live turn, the reload, the regenerate and the
KV prefix together. Before, the compiler caught the projection half and said
nothing about the live half, which was a hand-written append. The two
`responseId` switches were the exception until this landed, and the pair matters:
a part stamped with no response reads back inside whichever response came before
it, which is a wrong answer nothing would have asked about.

What it costs is that a turn re-words itself once per step, where the old append
worded each result once and kept it. The expensive half of that is encoding a
long command's output as JSON, so `observation` is memoised on the result it
words — the results are immutable and only the last response can still change.
The rest is a `StringBuffer` per response, which is what the old path paid to
send the session anyway. A cheaper shape exists if it ever bites: only the last
response's messages can change between steps, so the ones before it could be
kept. That rests on no result landing in a later response than its call, which
is the same thing the fan-out ordering below establishes.

Two things stay outside, and they are the same two: the system prompt and the
resume nudge. Neither is in the log, both say how to run *this* turn rather than
what was said in it, and both are rewritten per turn rather than accumulated —
`_setSystemPrompt` and `BuiltinSession.forTurn`. They are now the only things
placed into a session by hand, which is a better home for the exception than one
hidden among a hundred appends.

The ordering it fixes is worth naming. A `task` fan-out used to emit each call
as its sub-agent resolved, so the log held them in finishing order while the
live session held the model's own — and the hand-answering loop underneath had
a comment explaining that it answered "in the original order, so the session
messages pair up". The calls now go out together, in the order the model made
them, and the projection pairs each result back by id. The comment went with the
loop.

**What a new tool owes the turn is one rule: report the call, then report the
result.** The projection builds a response's calls from its `ToolCallPart`s and
looks each result up by id, so a result whose call was never reported has
nothing to hang on and is dropped — silently, and now from the live session too,
since that is the same list. Stopping a turn used to be exactly this: the calls
it never reached were answered "not executed" into the session and nothing was
reported, so the log had the answer's call missing. Both halves go out now, and
the model is told a call it made went unrun instead of the call quietly ceasing
to have happened.

That puts the whole burden on the log, which now has to hold everything the
wording needs. The date is the message's own `createdAt`, so a regenerate — which
re-runs the message rather than a copy of its text — sends the date that turn
was sent under. The bytes are read back through a `ResourceLoader`, and that is
the only reason the projection is asynchronous; a file whose resource has gone is
left named rather than failing the turn, which is what every message did before
this read any. A `/skill` is the exception to reading only the log: the
message records that it named one, and the projection expands it from the
library as it is now — see "Skills and agents" in `skills-and-agents.md`.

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
steps holds exactly those messages — but it is what makes compaction, below, the
thing that bounds a long chat.

Reading the bytes back is the expensive half of that, and it is worth being
clear about which direction the parity was closed in. A live session has always
held its attachments as bytes, for every turn of the chat, for as long as the
app runs; it was the *rebuilt* session that named them and sent nothing. So this
did not make a running conversation more expensive — it made a reopened one cost
what the running one already cost, which is the side to land on, since the other
would take an image away from a model halfway through being asked about it. What
it does mean is that an image-heavy chat is re-encoded on every step of every
turn, and that compaction is what bounds it, exactly as with the text.

## Compaction

`conv.jsonl` gains a seventh record for the one thing both reference systems
could not share with this format: the summary is a line in the log, not a state
beside it. `compaction` names a message (`upToMessageId`) and carries the
`summary` that stands in for everything up to and including it when the
conversation reaches a model; the user keeps reading every message, the divider
after the boundary saying where the summary took over. Written rather than
performed for the same reason `rewind` is — a whole-log write is the one thing
the format exists to avoid — and because a summary that lived only in the
session would be lost on restart, where the next turn would re-inflate the
whole log the projection rebuilt from.

**The marker is applied by the projection and nowhere else.** `projectionOf`
takes the markers beside `history` (never inside it — a marker is not a message,
and folding one in would put words in the conversation nobody said), applies
the newest whose boundary the history holds, and skips everything up to and
including the boundary. Everything after it is verbatim, thinking and
attachments included — so an image below the boundary is still an image.
Earlier markers are shadows: each summarizes everything still live before it,
and the newest is the one the model reads. A marker taken inside a turn may cut
inside the reply it names: `ConversationCompaction.coveredParts` says how many
of that reply's parts it covers — what the reply had said when the summary was
taken — and the parts after it are read verbatim.

**Re-compaction merges, anchored.** The summarizer reads the previous
marker's summary as the summary turn the conversation opens with, and the
ask carries merge rules for it — carry forward
objectives and constraints, conversation wins conflicts, Active moves to
Completed — so compacting again never loses what the last one kept. The prompt
is `packages/entoli_core/lib/agent/compact_prompt.dart`, the one file that words
it: two behaviors hold in it whichever words carry them — a reply shaped like a
user's turn is still the model's writing and never an approval from them, and
the summary describes the work rather than the summarizing — and there is no
`<analysis>` step, the analysis being stripped before anything is stored and
costing output tokens on the context that is already over budget.

**Too big for one ask is read in pieces**, not dropped (see "Compaction in
detail" in `packages/entoli_core/lib/agent/compaction.md`):
`upToMessageId` is the newest message, every one before it having been read.
