# The plan, on screen

The detail behind "The plan, on screen" in `AGENTS.md` — the plan's card, its
page and the bar's checklist button, and where the plan they draw is read
from. Read it when changing the plan's drawing.

## The plan, on screen

A `present_plan` call draws the plan it put to the user as a card
(`PlanCardView`, kind `entoli.plan`), labelled by `PresentPlanActivity`: every
task with whether it was done then, each opening to its details as markdown.
The call carries the card (`ToolCall.card`), snapshotted from `PLAN.md` when
the call started, so the plan is on screen above the Go panel and a later edit
to the file leaves what was presented as it was; the card's button opens
`PlanPage` for the plan as it stands now. The bar carries a checklist button
beside the running-turn spinner for as long as the chat has a plan, opening
the same `PlanPage` (`plan_page.dart`), the same list (`PlanTaskList`) with a
progress bar over it; on a compact bar that button is a labelled item in the
bar's menu instead. It opens in a drawer over the chat, as the chat's
settings do, and as a page when narrow.

The page and the bar button read `PLAN.md` off the chat's workspace through the
host's `plan`, not off a call: they show where the work stands now, ticks
included. In the app that is `planProvider`, which reads again when
`planRevision` moves — a result landing for a plan tool or a `write`/`edit` —
or when a plan record moves the plan's state, so a pause or clear shows the
file it left, rather than watching the file; a `bash` that rewrote it is picked
up at the next. A mirrored chat's plan is asked of its home device over the
sync channel (see "Attachments" in
`packages/entoli_app/lib/data/sync/mirroring.md`), so the page draws it at
either end, while the card's snapshot travels in the log with the call.
`PlanPage` shows the state where it is not active (paused, done, cleared)
beside the progress, read off the host's `view`.
