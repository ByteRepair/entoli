# Hearing what was left running

See `subagents.md` for the section index.

## Hearing what was left running

A job, a sub-agent sent off with `background: true` and a sub-session all
finish after the call that started them was answered. Each finish is a
`BackgroundReport` (`model/background_report.dart`), posted to the chat's
`ChatInbox`, which the backend holds per chat; the inbox is the one record of
what the agent has not heard, and nothing else keeps a list of its own.

A report is heard one of two ways, and only once. While a turn runs, the next
tool result carries every unheard report's `note` (`ToolResult.notes`, beside
the output rather than in it, since an answered question's output is data).
Between turns the room wakes the agent: on a report with no turn running, it
starts a turn whose prompt is the report's `notification`, a
`<system-notification>`, and marks it told. A report that lands while the last
reply is being written has no call after it, so once a turn is over and the
room quiet, the first unheard report wakes it the same way; a turn that was
stopped or failed wakes nothing, and the report waits for the next call or the
next turn that ends settled. The room does the same right after it loads,
which is how a sub-session's report reaches a parent nobody had open.

**What was stopped wakes nobody**: a job stopped, a sub-agent stopped, a
sub-session whose turn was aborted. Whoever stopped it knows — the agent
stopping one by its own `stop`, the user by their own hand — so its
`notification` is null and the agent hears of a stop the user made only as a
note on its next tool result. Nor does a sub-session's turn the user drove: the
agent did not ask for it, and hears it at its next step. One report is one wake, so a watcher that keeps dying
cannot loop. Two conversations, or an agent and its own background work, can
still wake each other, so reports start at most `Background.maxWakesInARow` (25)
turns before the user says something, counted off the log (`MessageSender.app`
on each wake's prompt) so a room let go and opened again counts on; past it a report waits, read at the next
step of the turn the user starts. The chat draws the wake's prompt as the app's note, not the
user's; see "When a turn is over" in
`packages/entoli_core/lib/model/room/AGENTS.md`.

The agent has no tool to wait with. Polling for a background sub-agent or
session would spend turns on nothing; being woken is the whole of waiting.
