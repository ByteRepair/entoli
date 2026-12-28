# Writing the log

See `conversation-log.md` for the section index.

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
