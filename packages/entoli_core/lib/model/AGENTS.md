# The conversation and its records

## The conversation log

`conv.jsonl` is a log of `ChatRecord`s, one per line, appended as a turn happens
and never rewritten. It was a JSON document, and a document has to be written
whole to stay parseable — so it could only be written once a turn was over, and
a turn killed halfway left nothing at all. A line is complete the moment it is
written, so the only thing a kill can now cost is whatever had not been appended
yet. That is what makes an interrupted turn something to offer to continue
rather than something to apologise for.

Eleven records. `message` opens one — before it holds anything, which is what the
empty assistant message at the head of a turn is — and its `siblingOf` names
what it is an alternative to, or nothing at all, which puts it on the end of the
thread being read; `replacesSibling` takes that one away rather than joining it,
and `references` records the `/skill` and `@agent` it named — see "Skills
and agents". `part` is one part of it, at an
index. `append` is more text
on the end of the part at an index. `turnEnd` closes the turn and says why:
`done`, `aborted`, or `error`. `select` says which of a message's alternatives
to read. `rewind` forgets a message and everything below it. `compaction` says
the conversation up to a message is summarized for the model, and still there
for the user to read — see "Compaction" below.
`callEvent` says something happened to a call after its turn — today, that
the background job it started ended (`jobEnded`). `retract` takes back a
reaction — see "Reactions". `goal` says the chat's goal moved, after a
message — see "Goals".

Nothing is mutable, so a part that changed is **superseded**: the same index
written again wins, and `replay` applies records in order, so the last one
stands. That is what lets a thinking block be closed after a tool call has
landed behind it — `_appendChanged` diffs the reply's parts against what it last
wrote rather than counting them, because the part that changed is not always the
last one.

`append` exists because superseding is the wrong shape for the common case.
Rewriting a growing reply whole on every checkpoint costs its whole length once
per second it streams for, so a local model answering slowly would write its
reply a hundred times over and decode all hundred copies on every open. Only
text grows a piece at a time, so `textGrownFrom` decides — a part that grew and
changed nothing else is written as the piece it grew by, and anything else is
written whole.

`turnEnd` matters most when it is **missing**: a log whose last message has no
`turnEnd` was being written when the process died, and that absence is the only
thing that can tell a reload the difference between a killed turn and a finished
one. `aborted` is kept distinct from `error` for the same reason — a turn
someone chose to stop is not one to offer to resume. See "Carrying on an
interrupted turn" for what reads all this.

`turnEnd` also carries the reply's `context`: what its last request held, the
segments estimated at four characters a token and the provider's own count
beside them where it gave one. On the close because that is when it is known,
and on the log so a rewind or a thread change takes the chat page's Context
bars with it. A `compaction` carries `chatTokens`, the conversation's estimate
with the summary standing in, which the bars read until the next reply measures.

Who wrote a reply, and what it took, is a `usage` record per model call, for
transparency: `provider` (the provider's id, as `meta.json` names one),
`model`, and `outputTokens`, what that call reported writing — left out where
the provider reported nothing, rather than a guess. Per call and not on
`turnEnd`, because a turn that is interrupted or killed has no `turnEnd`, and
its calls cost what they cost. The recorder holds a call's record for the
reply's next write rather than opening the file for it alone — a call's end is
always followed by one: its tool call, an error, the close, or an interrupt's
last checkpoint — so the record is on the log however the turn ends, short of
a kill in the instant between. A reply's tokens are the sum
of its records and its provider and model the last one's, folded by
`Message.withUsage` both here and live from the `ContextEvent` each call ends
with, so a reload and the screen agree. Nothing draws them yet.

`callEvent` is a record written **between turns**, as `goal` can be — a
pause or a clear with nothing running. A job outlives the turn that started it and usually ends when nothing is running. It goes
through the room's one append queue like a turn's records, so lines never
interleave, and it names a call rather than a part's index, so a job ending
while the turn that started it is still writing that reply cannot collide
with the reply's own parts. It carries a `kind` and its `data` as plain JSON,
and replay keeps every kind in `Chat.callEvents`, the last of a kind per call
standing, whether this build reads it or not: a log a newer build wrote with
a kind this one does not know reads whole here, where a new record type
would stop `decodeLog` at its line. A new kind of late event is a kind name
and a typed reading in `CallEvents`, not a new record. A turn's
`copyWith(messages:)` leaves the map alone. It is never projected: the model
hears how a job ended through the next tool result's notes.

The room is where a job's two halves meet. It holds the backend's running
jobs as `ChatViewState.runningJobs`, and `ChatViewState.jobOf` answers by the
call: `JobRunning`, `JobEnded` from the call event, `JobLost` with the app
that ran it, or on a mirror `JobUnheard`. The backend sends a job's end,
synchronously, before it drops the job from its list, and the room applies
it at once, so a job is never read as neither. Both halves of the call event
rule — replay's fold and the room's live write — are `withCallEvent`.

Rewinding is a record rather than a truncation because shortening a log means
rewriting it, which is the one thing the format exists to avoid. It is also the
one record whose meaning did not have to change when the log became a tree: in a
conversation of one thread, everything below a message is everything after it.

`replay` is deliberately liberal: a part naming a message that is not there, or
an index past the end of one, is skipped. The reader's job is to salvage a file
written by a process that could be killed between any two lines, which is also
why `decodeLog` stops at the first line that will not parse rather than failing
— appends are ordered, so a broken line is the one the kill landed in and
everything before it is whole. Both live in `chat_log.dart` with the record
types, so the one file that describes the format is the one that reads and
writes it.

There is deliberately no whole-log write. `ChatStore` offers `append` and
nothing else for a conversation, because a whole-log write is the truncation the
format exists to avoid — a chat assembled in memory is
`append(id, recordsOf(messages))`, which is what the tests seed with.

Two writers would interleave lines, so the room's appends go through one queue
(`RoomLog`). Queued work reads the state when it runs rather than capturing it,
so calls that pile up behind a slow write collapse into one no-op each. Not the
serialising queue rejected above: that one was in the store and made a read wait
on a write, this one is per-room and write-only. It has a trap of its own — the
chain starts null rather than at a completed future, because a `Future.value()`
built on a widget test's fake clock only completes when the tree is pumped, and
the first append is awaited from inside `runAsync`, where nothing can pump.
`TurnRecorder` writes a part the moment it lands, from `addPart` /
`_endReasoning` / `_appendError` rather than from the event arms that call them,
so a new kind of event cannot forget to log what it added. Text is the exception
and goes on a one-second timer, since it grows with no event to hang a write
off. That timer is one-shot and re-armed by the next delta, not periodic: a
timer that rearms itself forever is a widget test that never settles.

One thing the format still wants: nothing compacts. A chat regenerated ten times
carries eleven copies of that turn's records and pays for them on every open.
Threads make that harder rather than easier: the copies are no longer dead
records to drop, they are alternatives the user can still read. So compaction
now starts with deleting threads, which is a thing to offer rather than to do.

### Threads

The log describes a tree, and `replayTree` walks the one path through it that is
on screen. An edit or a regenerate no longer discards the turn it replaces: it
opens a message naming the one it stands beside, and the two are threads at that
point in the conversation. `Chat.messages` is the thread being read;
`Chat.branches` is, for each message on it that has any, the alternatives
written there — which is the `2/3` under the message and what its arrows move
between.

**The tree edge is `siblingOf`, not a parent.** `MessageRecord` carried an
unused `parentId` from the first version until this landed, and naming a parent
there cannot express the case that matters: editing the *first* message of a
chat produces an alternative whose parent is nothing, which is the same null a
message written before threads uses to mean "on the end of what is already
there". Naming the **sibling** has no such collision at any depth, including the
root, and it leaves every existing log exactly as it was — naming nothing, each
of its messages continues the one thread it has, which is what they meant when
they were written. There is no migration and nothing to version. `parentId` went
with it, having never been written or read; the parent is `replayTree`'s to
compute, and a `Message` on its own cannot answer which thread it is on.

It is a field rather than a record of its own, which is what this was first
built as. A separate `branch` record written before the message it introduces
splits one fact across two lines, and the format's whole claim is that a line is
complete the moment it is written — so it needed a pending map in the reader, an
ordering contract in the writer, and a comment at each end saying so. A field
has no order to get wrong.

Which thread is being read is itself a record. `select` is appended as the user
cycles, so what they were reading survives a reload; the last one written wins,
the way a superseded part does. With none, a branch point shows its newest
thread — a regenerate just asked for is the one to be looking at.

**A turn that said nothing is replaced rather than kept beside.** Stop a turn
before the model has written a word and regenerate it, and there is nothing on
the thread it would leave behind: a `1/2` whose first page is blank is worse
than no counter. `Chat.worthAThread` is the rule, and it asks two things —
whether the reply holds any parts, and whether it is still the end of its
thread. The second is what stops the tidy-up eating a conversation: kill a turn,
type something else, and the empty reply now has everything said since hanging
under it, which is not something to delete for a counter. An edit never meets
this, since the message it branches at is a prompt the user typed.

Replacing is `replacesSibling` on the same record rather than a `rewind` written
after it, for the reason `siblingOf` is a field at all: a turn standing in place
of another is one fact, and one fact is one line. Written as two records it
worked, and only in that order — the new message has to join its siblings while
they are all still there, or it lands on the end of whichever was left instead
of beside them. That is a write-order contract, which is what this format is for
not having. `replayTree` does the same two steps in the one arm that reads the
record, and the order lives in the four lines that do them.

### Merging two logs

`ChatMerge` (`model/sync/chat_merge.dart`) joins the log of a chat that went on
in two places, as records appended to the home device's. No deletion has to be
written down for it: a log is never rewritten, so a message it names and no
longer replays is one that device deleted. Two records exist for it.
`MessageRecord.follows` names a parent outright, the thread being read saying
nothing about where another device's message goes. `prune` forgets one message
and lifts what followed it, where `rewind` would take replies its device never
saw.

`replayTree` stays as liberal as `replay` was. A `branch` of a message that has
since been deleted is not an error: the message it introduces goes on the end of
the thread instead, which is where it would have gone had the record never been
written at all.

What a branch does to the conversation is said twice, deliberately.
`Chat.withTurn` is what `replayTree` will make of the records once they are on
disk, worked out in memory so that pressing Regenerate does not cost a reload of
the log to draw. The two have to agree, and what keeps them honest is a test
asserting that the chat on screen and the chat a reload reads are the same one,
branches included.

Moving between threads is deliberately *not* worked out in memory, and that is
the split. `selectThread` and `deleteThread` append their record and load the
chat back, because which messages another thread leaves live is `replayTree`'s
to answer, and a second version of that walk is a second version to disagree.
That reload is why a thread change is refused while a rewrite is in flight
(see `ThreadChanges` and `Rewrites` in
`packages/entoli_core/lib/model/room/AGENTS.md`): a held-down arrow would
otherwise compute each move from a conversation the previous load is about to
replace.

Starting a turn on a thread the model has not been down is where the session
has to be forgotten, and that rides on `sendPrompt` as `replaces` rather than
being a `resetSession` the caller makes first. Same reason `history` does — see
"The projection": a separate call is one a caller can forget, and forgetting it
is silent, the model answering fluently from the thread the user has just left.

### The projection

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

### One accumulation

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
library as it is now — see "Skills and agents".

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

**A result is worded once too, by `toolResultText`**, and that was the same bug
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
which is the next section.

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
steps holds exactly those messages — but it is what makes compaction, above, the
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

### Compaction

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
and the newest is the one the model reads.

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

**Too big for one ask is read in pieces**, not dropped (see "Compaction (the
`compact` callback)" in `packages/entoli_core/lib/agent/AGENTS.md`):
`upToMessageId` is the newest message, every one before it having been read.

### Callbacks, and the wired skill

A `/skill` flagged `metadata: invocation: callback` runs code instead of
expanding its body as a prompt template — the same one `/` namespace the
opencode-era offered commands under, where frontmatter decided what a send
meant, restored under the built-in backend with the key the spec's `metadata:`
map carries. What the callback does is the closed set in
`packages/entoli_core/lib/model/wired_skill.dart` (`WiredSkill`), and the
bundled `compact` and `goal` skills are the ones that ship. The body of a wired
skill is the user's documentation, never sent to a model — `promptReferences`
does not record one and `expandedPrompt` refuses to expand one, so the
conversation never gains prose pretending the model read it.

**The check is the `shellBypassCommand` pattern**: one function read by every
place that must not route a callback message to a model. The dispatch is in
`ChatRoom.send` before the room's guards (refusing, not queueing, while
a turn runs — a callback mid-turn is the session the turn is rewriting), and
the same read covers the title namer, the resume offer (`endsUnfinished`), the
composer's dress-up, and the Omada author stamp. A name in the enum dispatches
whether or not the library still holds the skill — the reader of a turn being
resent cannot ask what the frontmatter said when it ran — which is also the
one cost: a user's own skill shadowing a wired name is not offered as prose.

`/goal` is the one callback whose turn can be a model's: setting a goal and
resuming one change the goal and then start the work. `wiredRunsModel` says
which, and the readers that keep a callback from a model ask it where it
matters — such a turn is resumable (`endsUnfinished`), and the title namer
names the chat from the objective. It still addresses nobody and never steers
(`isCommand`), so it goes to Athena.

### Goals

`/goal <objective>` is Claude Code's `/goal` and OpenCode's, with the same
split of who decides: the working model never marks its own goal done. Each
time a reply ends with no tool call, a reviewer reads the conversation and
answers met, carry on, or blocked; the agent's claim is not evidence. See
"The agent loop" in `packages/entoli_core/lib/agent/AGENTS.md` for the review
itself.

**The goal is the log's.** Every change to it is a `goal` record —
`set`, `resumed`, `paused`, `cleared`, `met`, `blocked` — naming the message
it comes after, as a `compaction` names its boundary. `answered` is the one
that changes nothing: a command with nothing to clear or pause and no goal to
resume, and `/goal` alone, still say what they found, as a row reading
`Goal answered: …`. `GoalChange.changesGoal` is the one place that fact is
written — `goalOf` skips them, the drawer says "No change" rather than naming
a state the row never left the goal in, and no kickoff is shown for one, since
none was sent. A chat with nothing said in it yet has no message for a record
to stand after, so the answer is said as its own message first, which is what
gives a `/goal clear` on a fresh chat somewhere to land. Replay keeps the ones
whose message is live, in thread order, as `Chat.goals` (`GoalMark`s), and
the goal as it stands is their fold (`goalOf`, read as `chat.goal`): a set
starts one, a clear ends it, the rest move the one there is, and a mark about
another objective — a verdict landing after a new `/goal` — moves nothing.
So a restart reloads the goal by reading the log, and a rewind past the
`/goal` that set it takes it away with the message, as a rewind takes a
compaction. Nothing keeps the goal beside the log; it used to live in
`meta.json`, and was moved here so that what the conversation shows and what
the goal is cannot disagree. A new record type is what a build from before
this stops decoding at, as `compaction` was when it landed.

**The room is the one writer.** `/goal <objective>` and `/goal resume` write
theirs as the turn opens (`GoalChanges.opened`), after the prompt; `pause` and `clear`
write theirs after the last message, mid-turn or not, and nothing else — no
message, no turn. The review is the agent's but the record is not: a verdict
that moves the goal (met, blocked, or the stall pause) goes out as a
`GoalEvent`, and the room appends it after the reply through the one append
queue, as it does a job's end. Each is applied to the room's chat at once, which
is what the running turn reads — `TurnSettings.goal` is a reader over the room's
copy, handed through `Agent` — so a pause mid-turn lands before the next review.

**Each mark is a row.** `entriesOf` puts a `GoalEntry` after the message the
mark names, drawn as an activity label — "Goal set: …", "Goal met: …" — that
opens a drawer with where the goal stood after it, why, and the goal prompt
the model was given (`goalKickoff`). See "A goal, on screen" in
`packages/entoli_app/lib/ui/chat/AGENTS.md`.

What reaches the model is the two commands that start work. `/goal
<objective>` and `/goal resume` are user messages as typed, and the
projection words them — `goalKickoff`, `goalResumedText` — so the model is
told the goal, that a reviewer will check the evidence, and to stop and say so
when blocked. The records are never projected. `/goal` alone (and Claude
Code's `stop`, `off`, `reset`, `none`, `cancel` for clear) says where the goal
stands, as an `answered` row — never as `status`, which is drawn only beside a
running turn's spinner and so is read by nobody at rest. A one-word verb is the
verb; anything longer is an objective.

`GoalStatus` is active, paused, met or blocked; only active is reviewed, the
rest are kept for the goal row above the composer to show until cleared —
`GoalStrip`, each button sent as the `/goal` command it is. The `+` menu's
New Goal is `goalStarted`: `/goal ` at the head of the field, so what was typed becomes
the objective.

**No cap on rounds of its own.** A send-back is a step of the turn it happens
in, so the turn's step limit — the one the settings already give the user —
is what bounds a run of them; OpenCode's fixed 50 would be a second limit on
the same thing, and one the user cannot set. A turn that hits it ends as any
does at its limit, offered to Continue, with the goal still active. What the
step limit cannot catch is a model that stops without doing anything, which
spends a step each time to no end: `maxGoalStalls` (3) reviews in a row after
stretches with no tool call, in one turn, pause the goal.

### Carrying on an interrupted turn

The design is deliberately dumb. Nothing resumes on its own, nothing is told to
the model about what the interruption may have done, and nothing is written to
tidy up a turn the user walked away from. Three routes out of an interrupted
turn, all the user's: press Continue, press Regenerate, or say something else
and carry on with the incomplete reply still in the conversation.

`endsUnfinished` is the whole of the classifier: the last message of the thread
being read, if it is a reply, and the last record naming it. `TurnEnd.resumable`
decides — missing means the process was killed and `error` means the turn gave
up, and nobody chose either; `done` finished and `aborted` is the one case where
the user has already said to stop. It is on the enum because two places ask, the
log's reader and the turn closing itself, and they have to agree or the
offer flickers on the next reload. `chatFrom` is the classifier and `replayTree`
together, and it is what both stores load through.

Only the **last** reply is asked about, and that is the rule rather than a
shortcut. Every turn is marked, so a reply in the middle of a conversation can be
left open — kill a turn, then type something new instead of carrying on, and that
one stays open for good. It is still not resumable: resuming appends to a
message, so continuing one from the middle would put new work before turns that
already happened and that the model has since built on. Nothing reads it either,
so nothing closes it; a tidy-up record would be written for no reader.

A turn the user opened with `!` is never offered either, whatever closed it or
failed to — the same rule once more. Resuming appends to the reply, and a
command has nothing to append: the only way to carry one on would be to run it a
second time, which is not continuing it. See "Running a command yourself".

**"Last" is now the last of the thread being read**, which means the offer moves
as the user cycles. Kill a turn, regenerate, and step back: the reply that was
killed is the end of *its* thread, so it is offered again and carrying it on
still only ever appends. That is the same rule and not an exception to it — the
reason the middle of a conversation is refused is that there are turns below it,
and on that thread there are none. It does mean `Chat.unfinished` is answered per
thread rather than per chat, so the `ResumeBar` can appear and go as the arrows
are pressed.

A turn killed before the model said anything is the one case with nothing to
step back to: it is offered to be carried on *and* it is what
`Chat.worthAThread` refuses, so pressing Regenerate takes away the reply
Continue would have appended to. Both are right — there is nothing in it either
way — and they are on screen together only because the offer is about the turn
while the counter is about what the turn produced.

One assumption is worth naming because it is invisible: an open log means nothing
is running only because a turn cannot outlive the process running it. The
foreground service does not break it — the turn stays in the app's own isolate
and the service only keeps that process alive, so the UI that comes back is the
one that never stopped listening. A second engine would break it, and that is
the reason there is not one. See "Staying alive off screen".

**A kill is no longer the only way to leave a log open.**
`ChatController.interrupt` does it deliberately: it cancels the agent and lets
the turn close with no terminal record, so the chat offers Continue exactly as
one killed with the process does.

It is deliberately not `TurnEnd.aborted`. That reason means the user pressed
stop, and it is the one outcome `resumable` refuses — the app does not offer to
carry on something somebody chose to end. Nobody chooses an interruption, so it
reads as what it is: a turn that stopped being written down.

The mechanism is one mark rather than a second teardown. `Floor.stop` takes
a `Stop` — `abort` or `interrupt` — and marks the turns' `Sitting` before
the agent is cancelled: cancelling closes the stream, so `Turn.finish` can run from the
stream's end instead of from the caller, and both have to decide the same
thing. The finish then reads a `TurnEnd?`, and null is the no-record case —
the same `?? true` that `endsUnfinished` makes of a log missing one, so the
state on screen and the state a reload would build cannot disagree.

**Anything that stops watching a turn it did not choose to end wants this.** A
voice session handing the microphone to another is one — see "Taking turns".
`AppSession.dispose` is the other, through `interruptLiveTurns`: a restore or a
relaunch used to abort every live turn, so work nobody stopped came back
recorded as though they had.

It reaches only the chats a `ChatController` is already driving, and a
trigger's turn now has one — `TriggerRunner` drives the turn through
`ChatController` via `TurnSender`, the same path the user and
`VoiceController` take, so `interruptLiveTurns` reaches it.

`Chat.unfinished` carries the answer out of the store as a bool — an id would
only ever be `messages.last.id`, an invariant nothing could enforce. The chat page
draws a `ResumeBar` above the composer from it, with the turn's age on it:
continuing one from ten minutes ago is a different proposition from continuing
one from a week ago, and only the reader can tell which this is. The room
sets the flag to what a reload would now say, so a turn that gives up is offered
straight away rather than only after the chat is opened again.

Continuing **adds to the same reply** rather than starting another. There is one
assistant message per turn and the interrupted turn is not over, so
`Turn.carryOn` seeds the recorder's `_logged` with the parts the log already
holds and a checkpoint writes only what this turn puts on the end. The message
is then closed by a second `turnEnd`, which is why the classifier reads the last
record naming a message rather than the first — and why `TurnRecorder.outcome`
is turn-scoped rather than read off the reply's parts, which is what it used to
be. One message was one turn until this landed.

`BuiltinAgent.resume` is `run` without the task, over a session rebuilt from
`projectionOf` the conversation **whether or not one is already held**. Not
because a held session would double anything — it holds those messages exactly
once — but so that carrying on in the same process and carrying on after a
restart put the same thing in front of the model. A checkpoint that failed is
swallowed on purpose, so a live session can hold more than the log does, and it
is the log the user is reading. What it adds — `continueTask`, the reason the
turn is being asked again — it takes away when the turn is over, so a session
that has been resumed is still one the log could rebuild; see "The projection".

`AgentBackend.resumeTurn` is a method of its own rather than a flag on
`sendPrompt`, because there is no prompt: no text, no attachments, no `/skill`
or `@agent` to expand. Its `@agent` prompt comes off the last user message of the
history — off that message's own record of what the name meant, so a turn
interrupted last week carries on under the agent it started under. What the two
share is `TurnSettings`, resolved once by `ChatRepository`.

The projection's answer to a call whose result never landed is the other half of
this, and it is **one wording for every tool**. Which tool it was is in the call
the model can already see, and refining "it may not have run" per tool is
second-guessing an interruption nothing witnessed — that was tried and removed.
It splits only where `_resultText` already splits, since an `ask_user` is answered
in prose either way. Answered rather than dropped, tempting as dropping a
re-runnable read is: the call is in `conv.jsonl` and on the screen, so a model
with no memory of making it is a model that disagrees with the conversation the
user is reading, and the thinking and any command that did land in the same
response would go with it.

## Starting a chat, and naming it

`createChat` writes the chat — `state.json`, the `meta.json` it was handed, and
the directories under them — and returns it. **What keeps an unused chat off
the disk is that nothing calls it until there is something to say**: the screen
with nothing selected is a screen rather than a chat, and it creates one as the
first message is sent. See "Nothing selected is a new chat" for that end of it.

It used to be the other way round. The repository held one *draft* — a chat
made but not written, with whatever `meta.json` would have said held beside it —
and the first `saveState` promoted it. That bought exactly one thing, an
untouched chat leaving nothing behind, and charged for it in every method that
could be handed a chat id: `openChat`, `saveState`, `retitle`, `loadMeta`,
`saveMeta`, `loadState`, `readRecords` and `projectOf` each branched on whether
this was the draft, `deleteProject` had to forget it, and `createHeadlessChat`
existed as a second creation path whose whole job was not to touch the one draft
slot — two reminders firing together would otherwise overwrite each other's.
Deciding *when* to create instead of *whether* to write buys the same thing and
costs none of that.

`ChatController` invalidates `chatListProvider` after it names a chat, and
`createChat`'s caller does the same for the chat it just made — those are the
only things that change what the sidebar shows. Refreshing it on
every message would re-read every chat off disk to draw the same list.

A chat is created as "New chat" and stays that way unless a **title LLM** is
configured. When one is, `ChatRepository` sends the first message to it through
`AgentBackend.ask` — one call, no tools, no session, not the agent — and
`cleanTitle` cuts the answer down to a title. Nothing waits on it: it is asked
while the turn runs, and it lands through `retitle`, which writes `state.json`
alone because the turn is still adding to `conv.jsonl`. A model that cannot
answer names nothing and the chat keeps the name it has; there is no turn to
report that on.

**`retitle` takes a chat id, not a `ChatState`.** The namer's copy of the chat
is from before the turn it is naming, and that turn's own `saveState` has since
resolved the TTL and written an anchor onto the stored one — so it goes through
`ChatStore.updateState`, which sets the title on what is on disk, with no other
save, move or delete of the chat between the read and the write. It used to write the
caller's copy back whole, which took the anchor with it: a temporary chat that
got named then had a TTL to be deleted on and no `tempTtlSince` to count from,
so no hourglass in the sidebar and no countdown in the bar, until a second turn
re-anchored it a day late. Taking an id is the fix that keeps: there is no
stale state to write.

`ChatRoom._openTurn` is the other half. `saveState` returns what it wrote
*because* it is not what went in, and the head of a turn keeps that return
rather than the copy it passed — otherwise the bar draws a chat with no anchor
for the rest of the turn, and everything the room writes from there carries the
gap.

A `!` message names nothing either, and `suggestTitle` is where that is decided
rather than in the controller that calls it — it is the same kind of rule as "no
title model is configured", and it belongs beside it. A command is not a thing
said, and asking a model to name one is a model call on the very turn the user
routed away from a model, in a chat that may have no provider at all.

`ask` is the capability, not the feature: the backend is the only route to a
provider, so a one-shot question belongs on it, while the prompt and the
clean-up are `packages/entoli_core/lib/model/chat_title.dart` and the
repository composes them.

`cleanTitle` exists because the reply names the chat verbatim. Every rule in it
is one of the prompt's instructions being ignored — a quoted title, a `Title:`
prefix, an explanation on the next line, thirty words instead of twenty.

### Suggested replies

A short ask beside naming, and two objects in `reply_suggestions.dart`.
`ReplySuggester` is the asking: built from the settings (Settings > LLMs >
Suggest replies, a role filled per provider like the title's, Off where there
is none, so no suggester), it holds every rule of when to ask (`wants`: the
thread ends in an answer, five prompts in, the last one a model answered;
a reaction is not a prompt) and the prompt, the last ten messages and at
most `suggestCount` replies back as JSON. "A model answered" is
`answeredByModel`, the rule Continue reads too: not a `!` command, nor a
callback that hands nothing to a model, so `/goal <objective>` gets
suggestions and `/compact` does not, and the model is shown a goal's
objective rather than the command. The controller asks it once
a turn ends `done` and nothing runs, a queued message drained into the next
turn being something still being written.

`SuggestedReplies` is what comes back: parsed out of whatever the model
wrapped its JSON in, held to the count, and dropping a reply over `maxChars`
(80, two lines of a chip on a phone) or one starting with `!`, which a tap
would run on the user's machine. It is kept on the log as a `callEvent` of its
`eventKind` keyed by the answer's message id: a late event about a reply,
which an older build or peer keeps without reading, where a record of its own
would stop its reader at that line. So it stays under its answer on a reload
and on a mirror, and `SuggestedReplies.of` reads it back.

The bubble draws it as `ReplyChip`s under the answer
(`MessageActions.suggested`), grown in so a following list is pushed up. Not
Material's chip, whose label holds one line: a tap sends what the chip says,
so a long one wraps to two lines rather than being cut. `pick` says where a
tapped one goes, a `PickedReply`: on the end where the answer is the last
thing said to, else beside the prompt said after it, as an edit of that
prompt is, its files included. `MessageActions.replyWith` carries it out
with `send` or `editAndResend`, so a local chat and a mirror do the same, and
nothing new crosses the wire.

## Skills and agents

`PromptLibrary` is the whole of what the composer's `/` and `@` menus offer,
and it is **per project**: the default project's is the base set every other
project inherits, and a project's own entry replaces a same-named default entry
for that project alone. A preset shipped for one
project is that project's alone, the generator tagging each with the project it
belongs to and the library filtering by that tag. The library is built from two `PromptSource`s in
precedence order: the presets embedded in the binary (see "On-disk layout"
below, for why they are code rather than assets, and for the per-project
tagging), then the user's own directory under the project. A skill
the user wrote replaces the preset it shares a name with, and entries come back
sorted by name, so the menu does not reorder when a source does. One library is
built per project at startup, because the directories are read off disk and
nothing downstream should wait on it; a skill dropped into the directory by
hand therefore does not appear until a restart, though nothing would break if it
did — a message resolves against whatever the library holds when it is
composed, and keeps the answer. The routes that buy a refresh are the places
that change the library from inside the app — the skills and agents settings
pages, at the app level and from a project settings page, and a `create_skill`
install — each reloads every project's library after it writes, so the change
lands without a restart. The same settings widgets serve both levels, under a
`project` parameter: a project's page writes that project's directory, and a
built-in's is the read-only view of the set it serves.

A skill is a **directory**, not a file: a `SKILL.md` and whatever files it runs
with. Its frontmatter is held to the [Agent Skills spec](https://agentskills.io)
— a `name` of lowercase letters, digits and hyphens matching the folder's, a
`description` of at most 1024 characters, and only the spec's keys
(name, description, license, compatibility, metadata, allowed-tools) at the
top level. Entoli's own keys (`argument-hint`, `user-invocable`,
`disable-model-invocation`, `invocation`, `listing`) live under the spec's `metadata:` map, which is
its extension point for per-client settings — see "The conversation log" in
this file's parent for what the flags do. `skillProblems`, in
`packages/entoli_core/lib/store/prompts/skill_validate.dart`, is the one
validator, and it runs everywhere a skill comes in: a `.skill` import refuses a
non-conformant package with the reasons, `create_skill` refuses a draft the same
way so the model can fix it in-process, the loader skips a folder that does not
conform with a log line, and `tool/gen_bundled_skills.dart` fails the build
rather than ship a preset the loader would skip. Nothing is migrated: a skill
that stops loading says so on its settings row and on the skill view page, and
the fix is to edit and reinstall it.

The folder is what a `.skill` import lands and what the base directory is, and
the spec requires it to match the frontmatter `name` — so the two diverging is
now a problem, not a normal state. Its body carries the base directory above
the template, because that is the one thing every reader needs and none can
work out. An agent is still one `.md` file: a system prompt, with nothing to
run beside it.

Beside the `.md` an agent may carry a face: a profile picture, `<name>.png`
in the same directory — a PNG, picked in the editor — or a Bot Avatar,
`<name>.avatar.json` (see
`packages/entoli_core/lib/model/bot_avatar/AGENTS.md`), one or the other,
written and removed with the agent. It is no part of the document: nothing
parses it, nothing back-ups it specially (a directory that grows a picture is
still carried by the members-are-files rule), and the model is never told of it.
The picture a project shows is read over the same tier walk the library answers
mentions with — a project's own answering over an inherited one — by
`readAgentPicture`, which answers an `AgentFace` and the `agentPictureProvider`
serves and the agents list, the editor and the Omada reply's avatar read. A
bundled agent has no picture until the user's own agent of the same name carries
one.

A skill has two halves to being reachable, and they are separate. **User
invocation** is a `/name` in the composer, offered while the skill is
`user-invocable` (the default); **model invocation** is the `skill` tool,
offered while it is not `disable-model-invocation: true`. A skill can be the
model's alone, the user's alone, or both: `user-invocable: false` drops it from
the `/` menu, and `disable-model-invocation: true` keeps it out of the tool and
of the system-prompt listing, so the model reaches it only because the user sent
it.

**How much of a skill the prompt lists** is its `SkillListing`
(`skill_listing.dart`), which words the line: `full`, `short` (the description's
first sentence), `name-only` or `hidden`. A bundled skill picks with
`metadata.listing`, `full` where it says nothing, since a model does not search
for what it cannot see was cut. The key is ignored on every other skill, the
user's and the marketplace's alike, and they get `SkillListing.installed`: each
is a cost in every prompt, so none may claim more of it. The rest of a
description is what `skill_search` answers with.

`PromptDocument` reads only the top-level scalars and the `metadata:` map —
`description` and the metadata keys are all the menu and the tool gates need.
The parsing itself is `Frontmatter`, in `frontmatter.dart`, its own file so the
build-time generators can read a skill's frontmatter without dragging the
freezed models into a checkout that has not run build_runner yet. The syntax is `_skillReference` and `_mention`, in
`prompt_library.dart`, beside the library they are read against rather than in
whichever layer happened to need them first. `activeCompletionToken` in
`CompletionField` has to agree with those two patterns: anything the menu
offers has to dispatch.

`/name args` expands to the skill's body with `$ARGUMENTS` substituted (or
appended); a name the library does not know is left alone, because it is more
likely a path. `/server:prompt args` is an MCP server's prompt instead,
fetched as the message is sent and kept on it (see "Prompts" in
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). The `skill` tool hands the model the same body through the same
`withArguments`, so the two routes put the same words in front of it. `@name`
hands the work to that agent: `/` puts words in front of whoever answers,
`@` names who should do it.

**What a message named is resolved once, where it is composed; what each name
means is read off the library every time.** `ChatRepository.composeUserPrompt`
is the only place a user's message is made, and it calls `promptReferences`:
the skill and agents the text names that the library knows go into the message
as `references`, as written — `/review`, `@researcher`, sigil included, so a
skill and an agent of the same name do not collide. A name the library did not
know is not recorded, so a path stays prose on every later reading even if a
skill of that name turns up.

It is on the repository rather than in `ChatController` because that is what
makes it unskippable. The controller was the only sender when this landed, and a
second one — a headless entry point, a share target that sends rather than
prefills — would have compiled perfectly while quietly sending the four
characters the user typed. Composing a message is now the same kind of thing as
resolving which model answers it: something the repository does for a turn, with
nowhere else to get one.

The names alone, not what they meant. A message used to carry a copy of each
body, so a year-old turn read the words it was sent with. That was half right
for an agent, whose body nothing read back — whoever runs as it is looked up in
the library when it runs — and wrong for a skill, which is a directory of
files: a copy of `SKILL.md` alone is a part of the skill out of step with the
scripts and references beside it, which the model is told to run and read as
they are now. So `/skill` is expanded at read time, by the projection, from the
turn's library — the project's as it stood when the turn began
(`expandedPrompt`). What that costs is said here rather than discovered:
editing a skill rewords every turn begun after it — a provider's prompt cache
misses once — and a skill since deleted leaves the turn reading as the `/name`
the user typed; a turn already running keeps the library it started with.
Flipping "Made using Entoli" does the same to every turn begun after it whose
skill has a `{{#signed}}` block: the turn's `TurnSettings.madeUsingEntoli`
carries the answer, and `PromptLibrary.withAttribution` resolves the skill's
body by it.

`mentionedAgents` reads the same list for the `@agent` half, which is why a
resumed turn is still handed to the agents its message named. Only the names:
the sub-agent runs under its file as the library has it when `task` runs. The
mentions stay in the text and are not stripped, so what the user reads and
what the model reads name the same agent.

**A mention of an agent not in the room is a delegation** (see "The room and
its participants" in `packages/entoli_core/lib/model/room/AGENTS.md`): the
participant answering is told so in the per-turn system message; the reply is
still theirs. The agent's prompt is not put under theirs: that runs its words
with none of its `tools:` limits and does the work in the conversation, when
`@` is what a user types to ask for a sub-agent. A turn with no `task` (a
built-in project that takes it away, a device with no shell, an Omada room) is
told nothing, and the mention is prose. Who is in the room, and so who a
mention promotes rather than delegates to, is the room's `Roster`.

`completions` is therefore **not** on `AgentBackend`: `completionsProvider`
is a family keyed by project, reading the project's library directly and
synchronous. The composer and the trigger editor pass the project they are in;
the repository's `composeUserPrompt` resolves the project's library through
`libraryFor`, so a message is composed against the same set the chat it lands
in will offer.

### Tools per agent

**An agent owns what it may use.** `AgentDefinition` (`agent_definition.dart`)
is an agent built over its `.md`: its instructions and its `tools:` list, the
tool ids it is offered among the ones an agent can be granted. With no list,
each tool's own default decides, which is what lets a tool exist for the agents
that name it and stay out of every other prompt. Every turn has a file to run
as — Athena's is bundled — and `AgentDefinition.blank`, no file and every
default, is only a new agent's starting point and what a name the library
has lost resolves to. `BuiltinAgent` holds one, and it is the same object
whichever way the agent runs: the `task` runner and a member's turn each
resolve it from the library and hand it over, and the offer narrows by it —
the request's tools, the dispatch and the system prompt's tool sentences all
read the one list, so an agent's prompt names only what it has. A mention in a
direct chat runs the agent as a `task` sub-agent, so its list holds there too.

The list is one scalar, `tools: read, bash(readonly)`, because `PromptDocument`
keeps scalars; a YAML list is read the same, comma-joined, and `tools: []` is
none. `Frontmatter.listKeys` is the only place a list is read at all: a list
under any other key is still dropped, so a skill carrying one does not start
failing the spec's key check. The editor writes no key while the switches sit at the defaults, so a
default added later reaches that agent, and keeps ids this build does not know.
Writing goes through `AgentDefinition.toSource`, which writes back the
frontmatter keys and `metadata:` it does not edit — a hand-written key survives
an editor save.

## Resending a message

Edit and regenerate run the turn again as another thread beside it, rather than
discarding what was there. The live session still holds the thread being left,
so `resetSession` drops it and puts back `projectionOf` the messages above the
branch — thinking, calls and results and all. This is where the "conv.jsonl is
the source of truth, re-inject context" rule is exercised, and the projection is
what makes it true rather than approximate — attachments and all, since it reads
the bytes back off `resources/` rather than naming the files.

**They branch at different messages, and that is what decides where the counter
lands.** An edit is a new prompt, so it is a thread beside the prompt it
replaces and the `2/3` is under the user's message. A regenerate is a new reply
to a prompt that has not changed, so the prompt is the branch point and is not
written a second time — the counter is under the reply, which is the message the
arrows actually move between. That is why `regenerate` no longer goes through
`Chat.promptOf` to rewrite the exchange from the top: it did, and it would have
put the counter on the wrong message.

Continuing an interrupted turn is deliberately neither of these. It adds to a
reply that is already there, so there is nothing to branch — see "Carrying on an
interrupted turn".

## Reactions

Any message can be reacted to — a reply, a member's, the user's own — with
one of six emoji (`Reaction`, `packages/entoli_core/lib/model/reaction.dart`),
from the smiley on its action row. **A reaction is something said, not a mark on
the message.** It goes on the log as a user message whose one part is a
`ReactionPart`, and from there it is a say like any other: the room schedules
it, the turn it starts answers it, a mirror sends it home (`SyncMessage.react`),
and the projection words it. No record type was added: a message is already what
the room routes, and a record beside the thread would need its own walk to say
where in the conversation it was made.

It is addressed to whoever wrote the message: the part carries that
message's `author`, and `Roster` reads it where it would read a mention, so
a member's reply is answered by that member in an Omada room and anything
else — the user's own message, any message once Omada is off — by Athena. It never steers: it answers something
finished, so while the room runs it waits its turn.

The part carries an `excerpt` of the message too, because the model is never
shown a message's id: a reaction can answer any message on the thread, not
just the last reply, and the excerpt is the one thing in what the model reads
that says which — the only copy of it, where a compaction summarized the
message away. `reactionTurnText` is the wording, the handle first where there is one:
`@build The user has responded with 👍 (thumbs up) to the message:` and the
excerpt quoted under it.

**`ChatRoom.react` is one verb that toggles**, and so is everything that
carries it — the drivers, `SyncMessage.react`, the picker's one callback. The
room decides: a message that already has that emoji live (`liveReactions`,
the one statement of what a live reaction is) has it taken back; anything
else is reacted to. The picker marks the chosen ones so the user can tell
which it will be. Reacting again after taking one back is a new message and
a new turn.

**Taking one back is a record, not a deletion.** It appends
`retract {messageId, retraction}`, naming the reaction's own message; replay
sets `Message.retraction` from it, and it comes off the message it answered.
The message stays on the log, because it was said. What happens to its turn is
the one decision, and the record carries it:

- **Its turn had started, or finished** (`afterItsTurn`): the turn carries on
  and its reply stays — deleting the thread is how to take that back, as for
  any reply. The model still reads the reaction, since the reply answers it.
- **It was still queued** (`beforeItsTurn`): the room takes it off the
  schedule (`Schedule.dropPrompt`), so no turn ever opens for it, and the
  projection leaves it out — as far as any model is told, it was never said.

**On screen it is not a row.** `drawnAsRow` (beside `endedSilently`, the
other message on the log alone) is what `entriesOf` and the chapter rail both
skip by, and the row a running turn appends to is the newest message that is
not a reaction — a reaction queued behind the turn does not take the spinner
from it. `reactionsOn` gives each message its live emoji, each once, drawn
at the outer end of its action row — the left under a reply, the right under
the user's own — with a divider between them and the actions.
They stay up while the actions fade, being what was said about the message
rather than something to do to it. The picker is a pill of the six over the
smiley, centred on it (`showAnchoredPopup`, a route like `showAnchoredMenu`,
so back, Escape and a tap outside close it). An edit is refused for a
reaction in the room itself: rebuilt from text, it would be lost.

## Attachments

The `+` button offers Image and File, and Camera where the port's
`canTakePhoto` says there is one (the phones; see "The camera" in
`packages/entoli_files/lib/AGENTS.md`). Image and File open the same chooser
and differ only in its filter, and all three share one path: `pickAttachments`
asks the `FilePicker` port (`entoli_files` behind it, faked in tests) and
hands back `Attachment`s of filename, mime type and bytes.

A paste is the other way in. `ClipboardFiles` answers what the clipboard holds
that is not text, and the composer's Ctrl/Cmd+V and its menu's Paste ask it
before the field's own paste, which runs only when it found nothing. The answer
is the runner's (`readFiles` on the `agent_chat/clipboard` channel, beside the
rich copy), since Flutter's clipboard reads text alone, and each runner ranks
the same way: a file list over text, because a file manager's copy carries the
names as text too; text over an image, because a spreadsheet's cells carry a
picture of themselves. A file comes back as a path the Dart side reads, or as
bytes with a name and type where the runner has them. Android's keyboards
hand an image over as inserted content rather than a clip, which the field's
`contentInsertionConfiguration` takes.

The menu is `ComposerMenu`, since the field's offers Paste for text alone. It
asks `hasFiles` first, which the phones answer from the clipboard's types:
reading it is what shows Android's toast and iOS's Allow Paste prompt. With no
files the menu is the field's own, whose Paste on iOS never prompts.
`PasteboardFiles` reads `UIPasteboard` itself, an item provider's load being
refused where the pasteboard's asks, and makes a HEIC photo a JPEG.

Bytes are saved under the chat's `resources/` and the message keeps a `FilePart`
naming the resource. That is what makes an edit or a regenerate work: the parts
are in `conv.jsonl`, so a resend passes the parts along and never touches the
bytes — `saveAttachments` is the composer's alone, and an `Attachment` is only
ever a file on its way to disk.

It used to be both. A resend read every attachment back into `Attachment`s so
the turn could be sent with them, and `saveAttachments` then had to notice they
were already saved and not save them twice. Once the projection read the bytes
itself, that whole round trip was reading a file to hand it back to the code
that had just written it — so the load went, and `Attachment.resource`, which
existed for no other reason, went with it.

It is also what the model sees. `projectionOf` reads each resource back through
the loader the backend hands it, so an image is an image on every reading of the
conversation and not only on the turn that arrived with it — the whole reason the
projection is asynchronous. A resource that has gone leaves the file named in the
text and nothing else, which is what every projected message did before this.

The store's resource I/O is async where the rest of it is sync: a JSON file is
small enough to write on the UI thread, an attachment is not.

## Triggers

A trigger runs a prompt at a moment, after a countdown, or on a file change —
in a new headless chat, or in the chat that registered it. The pieces are
`Trigger` (the model and its sealed `TriggerSource`, `trigger.dart`), three
`TriggerKind`s (the behaviour, `trigger_kinds.dart`), `TriggerManager` (the
fire path over the kinds, `trigger_manager.dart`), and `TriggerRunner` (the
headless turn or the same-chat drive, `trigger_runner.dart`). The platform
halves are `ReminderAlarms` (the clock and the notifications) and
`FileWatches` (`file_watches.dart`; the impls under `data/local/`). The store
is `FileTriggerStore`, over `<dataDir>/reminders.json` — the file name the
reminder feature gave it, kept because a rename is a migration. A record in
the flat `at`/`repeat` shape a reminder was got its `source` from 8.4.0's
migration, so `Trigger.fromJson` reads one shape.

### The layers

- **Model, no behaviour.** `Trigger` and `TriggerSource` are data and JSON:
  schedule (`ScheduleSource(at, repeat)`, the reminder shape),
  `TimerSource(duration, registeredAt)` — "in thirty minutes", anchored by
  whoever registers it (the provider's `registerFor` re-dates a parse's
  placeholder to now) — and `FileSource(paths, events, cooldown)`. The
  recurrence arithmetic moved with the reminder, statics on
  `ScheduleSource`.
- **Kinds, the behaviour.** `TriggerKind` answers five questions: does this
  trigger match me; is it armed; what to watch; whether to defer the fire;
  and what it is next. The registry is the manager's parameter — a source is
  added by a line there, and nothing in the manager or the tools switches on
  kind. `ClockKind` is the schedule and timer share: the alarm diff, the
  catch-up at launch, the in-process timer, and the defer-to-alarm dance,
  all moved off the scheduler it used to be. `FileKind` is watchers over
  resolved roots — one root one watcher, per-trigger cooldowns, fires only
  while the process runs (nothing on any platform re-delivers inotify to a
  process that was not there) — paths resolved where the watch is built,
  through the file tools' own `resolveWorkspacePath`, so a stored
  `project:notes/` means what a `read` would have opened.
- **The manager** is the room's side: the kind registry, the single fire
  path — claim before the first await, defer, run, notify, stamp, reload —
  and the nudge. It owns no timer, diff, or watcher of its own: every one of
  those is the kind's.
- **The runner** resolves the target. `chatId` null is the reminder flow —
  `repo.createChat` with the trigger's meta, `headless` and
  `approveMode: never`. A chat id drives the turn in that chat, not
  headless (its `ask_user` has an owner); a chat that has been deleted
  disarms the trigger, with a notification saying so, and never re-points
  the prompt at some other conversation.
- **The sender** (`TurnSender`, `turn_sender.dart`) is the one
  `ChatController.send` path, as before — and the one Shortcuts' Ask
  takes, which is why it is not named for triggers.

### The agent's own

`AgentCapability.trigger` is what offers the trio (`trigger_set`,
`trigger_list`, `trigger_remove`); a sub-agent is not offered it (it is not
its own chat's), and a headless turn is — a reminder may arm its next run.
The registry the turn reaches is `ChatTriggerRegistry` — one chat's face
over the list — built by the backend like `saveArtifact` is, with the
provider's notifier behind it, so a registration is on disk and under watch
the moment the tool answers. The chat's project travels with the registry:
a timer's `registeredAt` is the registering moment, and the member a
`trigger_set` names is checked against that project's library there — an
unknown one refuses the registration with what was not found, the model's
error to fix. `trigger_set`'s parse is
`triggerDraftFromArgs` and the registry anchors and stores; a timer's
`registeredAt` is the registering moment, not the parse's. A one-shot whose
moment is already past is refused at registration — `triggerScheduleProblem`,
the editor's future-guard shared at the anchor site — since a trigger armed
against nothing answers success and fires nowhere.

### Who a fire addresses

`Trigger.member` is a name an Omada room routes the fire to, wherever the
fire lands — one shape, no branching on the target: a chatless fire makes
its headless chat with the member as its first speaker, a same-chat one
queues on the member's FIFO. The runner puts the sigil'd mention on the
head of the send text (`prompted(prompt, reason, member:)` — the one
wording, the mention ahead of the prompt, the kind's reason below), and
everything after that is the room's own machinery: the composer resolves
the reference into the message's references, `Roster.mentioned` reads them, the
FIFO and the author stamp follow, and the fire is generation zero — the
user's own message analog, uncapped itself, its handoffs capped. In a
direct chat the fire is Athena's; the mention rides inline as instruction
material, the same rule any message the user sends takes. Validation lives
where the library happens to be — registration and the editor — while a
stored member later deleted is not re-checked: at fire time a name the
library does not hold is prose, which the room's mention filter already
answers.

### What a fire says

The kind words its reason ("schedule: <the moment>", "file <path>
changed"), and the reason rides in the prompt the runner sends — a line
below what was set, so the log says why a turn started. The completion
notification words the outcome as it always did, "Ran late" where catch-up
found it so. The completion notification's tap is the chat the turn ran in,
whatever the target; a same-chat trigger's completion is the conversation
itself, and the notification is where it answers for a turn that finished
unwatched.

## On-disk layout

`<dataDir>/projects/<project>/` holds `chats/`, `workspace/` and `memory/` (the
project's memories), and `project.json` — the project's own overrides: the
temporary-chat TTL, the command environment, whether it keeps an auto-memory
store, and its work folders (`writableDirs`; see "Work folders" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`). Every project is a directory
under `projects/`, the default included.

A chat is `chats/<chat-id>/` with `state.json`, `conv.jsonl`, `meta.json`,
`sm.json` (its dynamic cards), `inbox.json` (unheard background reports,
created on first use), `resources/` and `subagents/`. Its commands run in
`workspace/chats/<chat-id>/`, inside the workspace the project shares.

`<project>/skills/<name>/` is a skill — a directory with `SKILL.md` and the
files it runs with, frontmatter per the Agent Skills spec; one that does not
conform is skipped at load and said on the view page (see "Skills and agents"
below) — and `<project>/agents/*.md` are that project's agents. The default
project's skills and agents are the base every other project inherits; a
project's own replace a same-named default for that project alone. An
Omada-on project puts My Team between them: `default` < `my-team` < project,
agents only (My Team ships no skills). Bundled skills and agents live in the
binary (`model/bundled_skill_data.dart`), written at build time by
`tool/gen_bundled_skills.dart` from `assets/prompts/projects/<project>/` (the
locally written skills and agents) and tagged per project, so the library the
model reads cannot be poisoned from the skills directory and a project sees
only what is its own.

**The presets are the local skills; the fork's skills are the marketplace's.**
Skills once bundled from `ByteRepair/skills` releases moved out: the
marketplace repo carries the skills tree as a submodule pinned at a release
tag and imports entries into `data/skills/` there (see the marketplace repo's
notes). What a release ships is the fork's (`RELEASE_EXCLUDED`,
`tool/release.sh`); the marketplace imports it, the app bundles none of it,
the Skills tab serves those entries internally, and the user installs what
they want. A locally written skill's licence files in its own directory,
registered per skill for the licence page (see "What the app is" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`). A non-text file (a font, an
archive) is embedded base64 beside its text siblings
(`BundledPromptFile.binary`), read back as bytes by the self-heal and export.

`<project>/skills-bundled/` is a read-only on-disk copy of the project's
bundled skills, only so `bash` can reach a skill's scripts (which want a real
base directory); it is self-healed
from the embedded data at startup (a drifted file re-written by checksum, a
stray deleted). It sits beside `skills/` so deleting one's own skill cannot
reach the presets.

`settings.json` holds the app-level model default, title model, classifier
model, `approveMode`, `environment`, `appTheme` and `llmProviders` (whose
entries carry no key: provider API keys and the TURN password live in the
secret store beside the sync identity, `AppSecrets`, out of a backup zip —
see "Backing it all up" in `packages/entoli_app/lib/ui/settings/AGENTS.md`),
and the user's global `AGENTS.md` — every turn in every user project — beside
it. `<dataDir>/reminders.json` is the user's triggers (reminders generalized
to schedule, timer and file sources) as one JSON list; the boot receiver reads
it with no engine running, hence the rename on write. The file name stayed
because a rename is a migration. `<dataDir>/instruction_files.json` holds
desktop-linked instruction paths and each project's switches; out of backups
and sync, being machine paths (see "Workspace instructions" in
`packages/entoli_core/lib/agent/AGENTS.md`). `<dataDir>/sync/offline/<device>/`
is a paired device's kept chats, laid out as `projects/` with a `copies/`
ledger (see "A chat kept offline" in
`packages/entoli_app/lib/data/sync/AGENTS.md`). `<dataDir>/integrations.json`
is switched-on integrations and what was filled in for those that sign in,
passwords in the secret store; out of backups and sync (see
`packages/entoli_core/lib/agent/integrations/AGENTS.md`).
`<dataDir>/mcp_versions.json` is the protocol version some MCP servers speak,
for the next connection; machine-local (see
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). `<dataDir>/bot_avatars.json`
is imported Bot Avatar definitions, one JSON list, offered beside the presets
in the avatar editor (see
`packages/entoli_core/lib/model/bot_avatar/AGENTS.md`). `<dataDir>/models.json`
is models.dev trimmed to what the app reads, refetched daily (see "The model
catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`). Data dir and
cache locations: `packages/entoli_paths/lib/AGENTS.md`. `WorkspaceProvider`
also reads the workspace half in Kotlin, for Android's Files app with no
engine running (see "The workspaces in the Files app").

The filesystem is a `FileSystem` from `package:file`, held by `AppConfig` as
`fs`: the disk where the app runs, memory in the share viewer. In widgets it
is `fileSystemProvider`; the workspace explorer's reads and writes are
`Workspace` over it, and `RenameWriter` writes through a rename. The core
imports no `dart:io`; native code passes `LocalFileSystem` where it needs one.
A missing path is `isNotFound` (`model/file_errors.dart`), since the disk
raises `PathNotFoundException` and memory the plain exception. Tests run on a
real temp directory (`packages/entoli_app/test/AGENTS.md`), the viewer's in
memory. `AppConfig` composes paths as plain `String`s — `dataDir` and every
helper, not `File` or `Directory` — joined with `package:path`. `exists`, `stat`
and kin are called sync — one metadata call
each, held by `avoid_slow_async_io`; the one async exception is the profile
page's linked-file check, which may sit on a stalled mount. Platform storage
answers stay in `core/platform/`.

`AppSettings.load` and `ProjectSettings.load` are synchronous and hot (the
shell asks for the environment per command, the registry for providers per
model call), so `Documents` keeps those two kinds of small JSON in memory:
read on first ask, written through on save copy-first so the next line sees it
while the rename lands. Nothing else is copied; the cost is that an external
edit after first read is not seen until restart.

Writes go through a rename: `writeAsString` truncates then writes, so a read
between finds an empty file — the title call renames a chat while a turn writes
beside it. A serialising queue was worse: a read waiting on a write deadlocks a
widget test whose fake clock only advances on pumping. `state.json`'s changes,
moves and delete take turns (`ChatStore.updateState`), no read waits;
`conv.jsonl` appends and has its own answer.

Chats are a `ChatStore` — one implementation, `FileChatStore`, the layout no
longer varying. `DirectoryPrompts` likewise reads the config's filesystem, so a
user's own commands and agents exist on every platform; `core/platform/` builds
both once for every platform.

## Read-only directories

The skills (bundled and the user's), the agents, and a chat's `resources/` are
the app's to write and the agent's only to read; each is locked at launch or
by the write that made it. On disk between app writes the write bits are off
(files and directories), so a command can neither change nor add or remove a
file. Every write goes through `ReadOnlyDirs` (`model/read_only_dirs.dart`):
`readOnlyDirs.of(path).write(...)` unlocks, writes, relocks. `promptDirsOf`
(beside the tier walk) declares each project's prompt directories; launch
locks every project's, and a turn's shells are kept from its own. One manager
per path, since that is what serialises a path's writes — two overlapping
would have the first relock under the second. A skills directory passes
`executable: true`, its scripts arriving from embedded data without an
execute bit. Modes are set through libc's `chmod` and Windows' read-only
attribute (`packages/entoli_shell/lib/file_modes.dart`), not the `chmod`
binary, which iOS will not spawn. A tree holding one is deleted through
`deleteTree`, which unlocks it first.

It stops accidents only: the same user can `chmod` back. The guests are why it
matters — proot's fake root and iSH's root would write through — and each is
patched to leave these modes alone; see "A whole Linux under proot" in
`packages/entoli_shell/lib/AGENTS.md` and "The workspace inside the guest" in
`ios/AGENTS.md`.

## Migrations

**A release that moves anything under `<dataDir>` carries a migration, in the
same PR as the move.** Its entry goes in `migrations.dart`: `migrations` is a
chain, oldest first, each entry written against the layout the one above
leaves and nothing older, so a directory several releases behind runs the
entries after it in order (0.1.2 to 0.1.3 to 0.2.0 to 1.0.0) and no entry
knows every earlier shape. Name it by the version being released —
`pubspec.yaml`'s and nothing else; see "Releasing".

`<dataDir>/version` holds the release whose entry last ran — not the app's
version: a release that leaves the layout alone leaves the stamp where it was,
so it always names an entry. A fresh data directory is stamped at the end of
the chain and runs nothing; one with no stamp is older than every entry and
runs all of them; a stamp naming no entry this build has was written by a
newer build and is left as is. `AppConfig.load` runs the chain, and so does
`restoreBackup`, a backup unpacking the layout (and stamp) of the build that
made it.

**A change to the data directory is an entry in the chain**, never a function
launch calls beside it: the stamp records it has run, and a restore gets it
too. What an entry lacks is passed to every entry, as `deleteTree` is. Beside
the chain are only `relocateDataDir` (before there is a directory to stamp)
and `deleteLeftovers` (what nothing reads and no launch waits on).

**Migration code lives in `migrations.dart` alone.** A reader knows today's
shape and a later build's (an unknown name falls back), never an earlier
one's: an entry rewrites an older file. Moving the data directory itself,
before there is a stamp, is `relocateDataDir` beside the chain — iOS's move
from Documents into the App Group.

Three rules. **A shipped entry is never edited**: an installed copy has run it
and will not again, so a change reaches only directories that were behind.
**An entry spells its paths out** — it gets a filesystem, the data directory
and a `deleteTree` that gets past read-only directories, not an `AppConfig`,
whose `workspaceDir` answers for this build's layout, not the one being
moved. **An entry does nothing where what it moves is absent**, since it also
runs over restored backups and directories where the user deleted the path.
Two layout changes since 1.0.0 have no entry: `commands/` became `skills/` (a
private app with no released directory, so a leftover `commands/` is simply
not read) and `memory/` (created on first use, never moved).

The first entry, 8.0.0's, names the main agent: every `conv.jsonl` reply with
no author became `@athena`'s, every say addressed to nobody addressed to her
(see "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`), and each message's
`documents` map became `references`, keys in order (see "Skills and agents"
below). Meaning changes are migrations as much as moves, so a reader never
holds a fallback for the old shape. Then: 8.4.0's gathers what readers had
been holding — settings under old names (`opencodeEnv`, `approveCommands`,
`localModelKvCacheChats`, `useProjectMemory`), provider entries from 7.0.0 or
older, and triggers in the reminder shape; a command rule's old `writes` key
is dropped, not carried. 8.9.0's marks every paired device's name the user's
(`renamed`), except a phone's bare "localhost". 8.10.0's drops the palette
keys (`primaryColour`, `secondaryColour`, `cornerRadius`, `systemPalette`)
from `settings.json`. `arm64-linux` (iOS alone, whose Linux became arm64)
deletes every CLI provider, moves the roles they held to a remaining provider
and turns `providerSet` off, so the next launch asks for a provider (see "How
Settings is built" in `packages/entoli_app/lib/ui/settings/AGENTS.md`); x86
Alpine, the CLI programs and Byte Repair's cache tools are
`deleteLeftovers`', which no launch waits on. 9.10.0's gives an install with a
title model the same model for suggested replies (unset is Off).
`model-by-model-sync` drops the one hash a pair agreed for all of a provider's
hand-added models, which sync one at a time. `voice-on-device` names the
on-device provider on a voice model saved without one, and turns
hold-to-talk into voice mode opening muted. `automatic-models` writes Off
where a model setting held nothing (nothing being Automatic now).
`memory-without-index` deletes each project's memory search index. The last,
`byte-repair-skills`, makes the built-in Byte Repair project ordinary with its
chats and workspace, or removes it where it had none. Removing an old name
from a reader is safe against sync only because every build on the current
`SyncIdentity.protocolVersion` already writes today's name: a peer sends
`toJson`, never a file, so the day one does not, the protocol is bumped with
the reader.

## Projects

A project is a directory holding its own chats, one shared workspace, and its
memories. The default project is `null` above the filesystem and
`projects/default/` below — one shape for every project, not one that is also
the data directory. `AppConfig`'s path helpers take `{String? project}`,
nothing meaning the default. `isProjectName` refuses `default`: a second way
to name it would be a second entry in every list.

A **built-in project** is shipped, not made by the user, and declared in
`builtin_project.dart` (`builtinProjects`: `anonymous`, `my-team`). It is an
ordinary project to the store (same layout, movement, chats can live there)
but `isProjectName` refuses its name, so it cannot be created, renamed or
deleted; `everyProject` offers it. What is special is what a *turn* in it may
not have, a `BuiltinProject` spec: which profile it runs under
(`ProfilePolicy`), project memory (`MemoryPolicy`), whether chats share its
workspace, which capabilities it takes away, and an optional bundled note
standing in for the instruction files. `anonymous` turns the first four off
and ships a note — no profile, no memory, unshared workspace, and its own
account of an anonymous chat embedded from
`assets/prompts/projects/<project>/system/` (`tool/gen_prompts.dart`) rather
than anything on the user's disk — so context and tools that would reach
another conversation are simply absent. A turn never meets a built-in
project: `ChatRepository._turnSettings` resolves the spec to a profile, a
memory, a `sharedWorkspace` flag, a `disabled` capability set and the bundled
note, and the backend sees only those.

Two workspaces reach a turn. The project's (`<project>/workspace/`) is where
work another conversation should find goes, and is `HOME` wherever a command
gets a project home — in a guest, whose one home every project would share,
and on Android, which has no real user home — so a cloned repository, an
installed package or a `~/.gitconfig` carries over and one project is one
environment; on desktops the machine's `HOME` stands across projects and `~`
is the user's real home. The chat's own is inside the project's
(`<project>/workspace/chats/<id>/`), the directory every command starts in;
the shell keeps whatever directory a command moved to, one per chat (see
"Running the commands"). What a chat *is* — its log and attachments — stays
in `chats/`, which the agent is never given a path to. File-tool paths may
prepend `project:` or `chat:`; `~` follows `HOME`, so on a desktop it leaves
the workspaces and is gated like any absolute path out.

`moveChat` moves two directories; `delete` removes two.

`ChatStore` is addressed by chat id alone, so `FileChatStore` knows where a
chat is: `_locate` reads a cache `list` fills, falling back to scanning
projects. It returns a record, since "in the default project" and "nowhere
yet" are both `null` and mean opposite things to a save. Where a chat already
is beats its `ChatState.project` — a stale UI copy must not write a moved chat
back — and the field only places a chat that is nowhere yet. Reading is the
same rule: `list` and `load` stamp each chat with the directory it came from,
so one moved by hand is in its new project.

`ChatRepository.sendPrompt` resolves the project as it resolves the model,
and passes it to the backend as a `sendPrompt` parameter. A draft answers for
itself: nothing is on disk to find, and its first turn can be sent before
anything writes it.

The sidebar shows one project at a time. `chatListProvider` holds every chat
in every project (one store read), and the sidebar filters on
`selectedProjectProvider`, where a new chat goes too. Switching projects
clears the selected chat, no longer in the list.

A project name is a directory name, so `projectNameFrom` makes input safe
(the model writes paths into it) and `AppConfig.projectDir` refuses anything
not one segment under `projects/`, every project path going through it. That
refusal is `isProjectDirName` — shape alone, accepting the default's and
built-ins' names since a chat can be in one. `isProjectName` is that minus
the names the app ships, and is what names a user project: a directory that
could not have been created as a project is not listed, so a stray `.git`
beside them is not an empty project.

## The automatic update

A desktop build replaces itself with the release the newest tag names. The tag
is read from where `https://github.com/ByteRepair/entoli/releases/latest`
redirects — no API, no rate limit — and compared with the running version by
`versionIsNewer`. `app_update.dart` holds the pure decisions (repo, the three
asset names, the comparison); `AppUpdateHost` in
`packages/entoli_app/lib/core/platform/update.dart` is the platform half — see
"The automatic update" in `packages/entoli_app/lib/core/platform/AGENTS.md`
for what putting a build in place means per platform.

The switch is Settings > General > Update, one app-level bool in
`settings.json`, **on by default and written only when off**, so an older
settings file gets the on default. The row shows only where the port serves
(`appUpdateHostProvider`, overridden in `main` like other platform ports;
`UnavailableAppUpdateHost` elsewhere — no phone sees a row). The check runs in
`main` at startup, unawaited: a tag is a network round trip and a release a
download, and nothing waits.

Nothing is put in place before the download arrives whole — bytes counted
against the declared length, the one truncation being the one that arrives as
success — and a check dying at any point takes back its own staging. The
check runs once per process, not per session: a restore's restart is the same
process, and a second check would arm a second Windows exit-waiter over the
first's. A debug or profile build checks nothing, a Linux not running from an
AppImage checks nothing, and a check with no network gets one `logFailure`
line and no retry.
