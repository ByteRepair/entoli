# A sub-agent's transcript

See `subagents.md` for the section index. "Their own transcripts",
"Following one while it runs" and "Carrying one on" are below.

## Their own transcripts

A sub-agent writes one, at `<chat>/subagents/<id>.jsonl`, and it is a
`ChatRecord` log exactly like `conv.jsonl`. That is the whole design: `replay`
reads it, `projectionOf` puts it back in front of a model, and a missing
`turnEnd` means what it means anywhere else.

Each exchange is two messages: what it was asked, a user message addressed to
the `@agent`, and its answer, authored by it and named after the call it
answers — the `task` call, or a `send_message` one. So the parent's log and
the transcript pair up by call id with nothing written down to pair them
(`exchangeIn`), and the projection is the sub-agent's own (`viewer` is its
name). A fork's transcript opens with the copied conversation. A transcript
from before follow-ups is one unauthored message named after the `task` call;
it reads the same way, an unauthored reply being the viewer's own.

It is written by the sub-agent's room, through
`ChatRepository.appendTo(ref, ...)`, the call a chat's room writes `conv.jsonl`
with; a sub-agent's state is its transcript, so there is no `state.json` for
one.

## Following one while it runs

The `task` drawer draws the transcript, and it follows the records the log
already writes rather than a second stream of events. `appendTo` appends
into the repository's `SubAgentFeed` as it writes the file: the feed
holds a running transcript in memory, seeded from disk for one being carried
on, and announces each append numbered by where it starts, as
`subAgentAppends`, which the drawer and the sync hub
both listen to; a run whose log has closed is let go and read off the file
from then on (`ChatStore.readSubAgentRecords`).

**The number is the whole of the consistency.** A reader takes a snapshot
and subscribes at two moments, and a broadcast stream delivers later than it
is written to, so an append can arrive that the snapshot already holds, or
one can be missed. `growTranscript` skips the first and calls the second a
gap, and the reader reads again. Nothing tries to make the two moments one.

The cadence is the recorder's checkpoint, a second, since that is when a
record is written. The drawer is following the log, not the tokens.

## Carrying one on

`BuiltinBackend._reviveSubAgents` runs before the resumed session is built. A
`task` or `send_message` call in the interrupted reply whose result never
landed is answered by `Delegation.resume`: the sub-agent's room carries its
own cut-off reply on (`ChatRoom.resume`), which is the user's Continue one
level down, so there is one mechanism and not two. Only where the
transcript's last message is that call's answer: a follow-up that never
started has nothing to carry on.

**Nothing asks, and nobody is told.** "Carrying on an interrupted turn" says
nothing resumes on its own and the three routes out are the user's — that is
about the top of the conversation, which is theirs. A sub-agent is machinery
inside a turn they have already said to continue, so reviving one needs no
button, no tool argument and no prompt telling the model the mechanism exists.
Reviving is also what makes the resumed turn honest: a fan-out of 75 that lost
five keeps the seventy that finished.

The revived results go out as ordinary `ToolResultEvent`s before the agent's own
events, so the reply on screen and the records in `conv.jsonl` both gain them
through the path every other result takes. They are folded into the history
first, so the session is projected from a conversation that already has them
rather than patched afterwards. What background work reported while the turn was cut
off rides the last of them as notes, as it would any call's result.

A call with no transcript is left alone. It never started, so there is nothing
to carry on and the projection's "this was interrupted" is the honest answer —
which is also why the two have to stay side by side.
