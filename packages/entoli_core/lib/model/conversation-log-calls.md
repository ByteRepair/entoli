# Call events

See `conversation-log.md` for the section index.

`callEvent` is a record written **between turns**, as `goal` can be — a
pause or a clear with nothing running. A job outlives the turn that started it
and usually ends when nothing is running. It goes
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

Two kinds today: `jobEnded`, that the background job a call started has ended
(its data a `JobEnd`), and `suggestedReplies`, the replies offered under an
answer — see "Suggested replies" in `starting-a-chat.md`. Both are written by
`CallNotes` (`model/room/call_notes.dart`), the room's one place for what is
kept about a call after its turn.

The room is where a job's two halves meet. It holds the backend's running
jobs as `ChatViewState.runningJobs`, and `ChatViewState.jobOf` answers by the
call: `JobRunning`, `JobEnded` from the call event, `JobLost` with the app
that ran it, or on a mirror `JobUnheard`. The backend sends a job's end,
synchronously, before it drops the job from its list, and the room applies
it at once, so a job is never read as neither. Both halves of the call event
rule — replay's fold and the room's live write — are `withCallEvent`.
