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

Thirteen `ChatRecord`s. `message` opens one — before it holds anything, which is what the
empty assistant message at the head of a turn is — and its `siblingOf` names
what it is an alternative to, or nothing at all, which puts it on the end of the
thread being read; `replacesSibling` takes that one away rather than joining it,
and `references` records the `/skill` and `@agent` it named — see "Skills
and agents" in `skills-and-agents.md`. `part` is one part of it, at an
index. `append` is more text
on the end of the part at an index. `turnEnd` closes the turn and says why:
`done`, `aborted`, `error`, or `stepLimit`. `select` says which of a message's alternatives
to read. `rewind` forgets a message and everything below it. `prune` forgets one
message alone, what followed it following what it did — see "Merging two logs".
`compaction` says
the conversation up to a message is summarized for the model, and still there
for the user to read — see "Compaction" in `projection.md`.
`callEvent` says something happened to a call after its turn — see "Call events"
in `conversation-log-calls.md`. `retract` takes back a
reaction — see "Reactions" in `reactions.md`. `goal` says the chat's goal moved, after a
message — see "Goals" in `goals.md`. `plan` says the chat's plan moved, after a
message — see "Plans" in `goals.md`. `usage` is one model call of a reply — see
"Writing the log" in `conversation-log-writing.md`.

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

See `conversation-log-writing.md` — "Writing the log": the room's one append
queue (`RoomLog`), what `TurnRecorder` writes and when, and the `usage` record
that says who wrote a reply and what it took. Read it when changing how a
record reaches the file.

See `conversation-log-calls.md` — "Call events": `callEvent`, the kinds it
carries today (`jobEnded`, `suggestedReplies`), and how the room reads a job's
end. Read it when changing what is kept about a call after its turn.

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

See `conversation-log-threads.md` — "Threads": the tree edge (`siblingOf`), the
`select` record and `Chat.worthAThread`, `replacesSibling`, `Chat.withTurn`
against `replayTree`, moving and deleting a thread (`ThreadChanges`, `Rewrites`),
and `replaces` on `sendPrompt`. Read it when changing how threads are written or
walked.

### Merging two logs

`ChatMerge` (`model/sync/chat_merge.dart`) and the two records that join the
log of a chat that went on in two places are in `sync/AGENTS.md` under
"Merging two logs". Read it there when changing how two logs are merged.

`replayTree` stays as liberal as `replay` was. A `branch` of a message that has
since been deleted is not an error: the message it introduces goes on the end of
the thread instead, which is where it would have gone had the record never been
written at all.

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
arrows actually move between. That is why `regenerate` looks the prompt up with
`Chat.promptOf` but replaces `chat.replyOf(messageId)` rather than the prompt:
replacing the prompt would have put the counter on the wrong message.

Continuing an interrupted turn is deliberately neither of these. It adds to a
reply that is already there, so there is nothing to branch — see "Carrying on an
interrupted turn" in `resuming.md`.
