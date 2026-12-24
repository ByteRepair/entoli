# The conversation log

See `AGENTS.md` for the section index. "Resending a message" is below too.

## The conversation log

`conv.jsonl` is a log of `ChatRecord`s, one per line, appended as a turn happens
and never rewritten. It was a JSON document, and a document has to be written
whole to stay parseable — so it could only be written once a turn was over, and
a turn killed halfway left nothing at all. A line is complete the moment it is
written, so the only thing a kill can now cost is whatever had not been appended
yet. That is what makes an interrupted turn something to offer to continue
rather than something to apologise for.

Twelve `ChatRecord`s. `message` opens one — before it holds anything, which is what the
empty assistant message at the head of a turn is — and its `siblingOf` names
what it is an alternative to, or nothing at all, which puts it on the end of the
thread being read; `replacesSibling` takes that one away rather than joining it,
and `references` records the `/skill` and `@agent` it named — see "Skills
and agents" in `skills-and-agents.md`. `part` is one part of it, at an
index. `append` is more text
on the end of the part at an index. `turnEnd` closes the turn and says why:
`done`, `aborted`, `error`, or `stepLimit`. `select` says which of a message's alternatives
to read. `rewind` forgets a message and everything below it. `compaction` says
the conversation up to a message is summarized for the model, and still there
for the user to read — see "Compaction" in `projection.md`.
`callEvent` says something happened to a call after its turn — today, that
the background job it started ended (`jobEnded`). `retract` takes back a
reaction — see "Reactions" in `reactions.md`. `goal` says the chat's goal moved, after a
message — see "Goals" in `goals.md`.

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
interrupted turn" in `resuming.md` for what reads all this.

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
serialising queue rejected in `on-disk.md`: that one was in the store and made a read wait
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

`ChatMerge` (`model/sync/chat_merge.dart`) and the two records that join the
log of a chat that went on in two places are in `sync/AGENTS.md` under
"Merging two logs". Read it there when changing how two logs are merged.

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
"The projection" in `projection.md`: a separate call is one a caller can forget, and forgetting it
is silent, the model answering fluently from the thread the user has just left.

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
interrupted turn" in `resuming.md`.
