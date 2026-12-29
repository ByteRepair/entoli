# Automatic retry rounds

See `AGENTS.md` for the section index.

## Automatic retry rounds

**A retryable failure is a blip the turn is carried on from, not an outcome.**
`ErrorEvent` says whether it was one — a connection that dropped, a provider
that hiccuped — and the turn answers by carrying itself on, the same
mechanism the Continue bar drives, up to the `turnRetries` setting (Off, or
1–10, default 5) with exponential backoff, 1s doubling to a 30s cap. The turn
stays `isRunning` across the rounds, the composer never flickers, and the
"Retrying (2/5) — connection lost" row is the existing `retry` view state doing
its job. When the rounds run out — or the failure was never retryable, a
rejected key or no model selected — the turn ends `TurnEnd.error` as it always
did, and the Continue bar is the way on.

The round is `Turn.carryOn`, which `resume()` calls too: there is
one carry-on mechanism, and a retry that built a second one would drift from
it the way every second copy here has drifted. The round re-opens the reply
**its own turn** was writing — passed by id — not "the last assistant
message": under overlapping turns (relay, a parallel fan-out) a sibling's
still-streaming reply can sit below, and resuming by position would re-open
the wrong recorder. The user-facing Continue keeps the last-reply rule, an
open chat with one unfinished reply being what it offers to carry on.
`turnDone` stays open across
the rounds — a trigger awaiting it, or a voice handover, gets one completion,
at the true end, not one per attempt. A stop — `abort` or `interrupt`
— ends the wait at once and is the turn's ending: the wait holds nothing.
One the user stopped is closed again as `aborted` after the failed round's
`error`, the last record standing, so a reload does not offer to carry on
what they ended. The policy is a `RetryPolicy` — the rounds and the wait
before each — read from `RoomSettings` at each failure; the wait is a
provider in the app (`retryBackoffProvider`), which is how a test holds a
round rather than betting on a clock.

Each failed round writes a `turnEnd error` record the next round's supersedes
— last wins, the same bargain parts make — and the recorder replaces a
*trailing* `ErrorPart` rather than adding another, so five rounds leave one
error block in the bubble, not five. Nothing follows an error in a round's
stream (it closes after the event), so trailing-only is the safe shape of that
supersede. The recovery case keeps the failed round's error part: resuming
appends to the reply, and the log has no deletion — the same shape a
user-pressed Continue has always left. The Retry button under a reply reads
the same shape from the other side: it shows when an `ErrorPart` is
*trailing*, since that is "the last round failed"; asking "is any error part
in the reply" showed the button under every turn a round had been carried on
from, whose stale errors stay in the parts.

**And when the rounds run out with nobody looking, the app says so.** A turn
that ends `TurnEnd.error` while the app is hidden (the `appHiddenProvider`,
written by the app root's lifecycle listener) posts a notification on the
"turns" Android channel through `ReminderAlarms.notify` — the same tap
machinery the trigger completions use, chat id on the content intent, so the
tap opens the chat through the existing `IncomingTriggerOpen` path. Gated on
`headless` being false, since a fired trigger's new chat is already notified
by the manager that ran it — a second notice would be a double. Not gated on
anything per-chat: the user said the failure is visible enough when they are
*in the app*, even on another chat. On every platform without a notification
route the port is the no-op it always was, and the failure waits visibly in
the chat.

Reminder turns auto-retry too — they drive the same host — which is the
point: a transient blip no longer fails a scheduled task. `MirrorChatDriver`
is out of this entirely; it runs no turns locally.
