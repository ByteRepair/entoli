# Triggers and the trigger editor

## Triggers

**Triggers** is drawn where the port is available — Android fires a schedule
with the app closed, macOS wakes it through launchd (both answer `schedules`
yes; see "Waking for a trigger" in `macos/AGENTS.md`), iOS delivers the moment
a notification whose turn runs at the next open (`schedules` yes too; see
"Triggers" in `ios/AGENTS.md`), Linux notifies what a trigger did but cannot
wake the process, and the page's description says which
(`ReminderAlarms.schedules` is the question) — and where the port is
unavailable it says so and offers nothing, the way a row for a missing device
would. The permission rows re-read on the way back to the app, since their
answers can only change while it is behind in the system settings the rows open.
The editor page is a route of its own; see "The trigger editor" below, and
"Waking for a trigger" in `android/AGENTS.md`.

## The trigger editor

`TriggerEditorPage` (`trigger_settings.dart`), over a `TriggerDraft`
(`packages/entoli_app/lib/app/settings/triggers.dart`), which holds what is
edited, says why it cannot be saved (`refusal`, shown on the page with Save off)
and builds what is saved (`build`): the name, the prompt, and one row of "When"
— a segmented choice over the three sources, each kind bringing its own fields
under it: a schedule its date and time and repeat, a timer its countdown
minutes, a file watch its paths, added one at a time, and its kinds of change.
Beside them "Address to": the member the fire names, from the trigger's
project's library, or nothing for the whole room — one field for both targets,
since addressing is not a property of where the fire lands. A stored member the
library has since lost keeps its place in the list marked `(deleted)` with the
line saying a fire will reach the whole room, and is kept or exchanged rather
than silently cleared. Each kind keeps its own answers while another is showing,
so switching to Countdown and back loses nothing; a project deleted since is
saved as the default. A `trigger_set` the agent registered is shown and not
saved: the page has no Save, and the list's switch and the bar's delete are the
whole of what is editable, since the prompt is its conversation's and an edit
would be a conversation rewrite from a settings page.

**The prompt is a `PromptField`**: what the trigger will send, rendered the way
the chat will render it, over the button that opens its page, shared with an
agent's system prompt and the instructions (see "Shared UI" in
`packages/entoli_app/lib/ui/widgets/AGENTS.md`). A trigger is written once and
read many times afterwards, so the page it is read on shows the message. It is
written in `PromptEditor`, completing `/skills` and `@agents` from the trigger's
project's library, since a trigger's prompt is dispatched through it. Leaving
with something typed asks first (`TriggerDraft.edited`, under `DiscardGuard`),
in the prompt's editor and on the trigger's page under it alike.

**Temporary chat names its Default** as the chat settings page's combobox
does: the new chat a trigger makes is a chat, so Default is the project's or
the app's answer, and the pick is written onto `meta.json` as it is.
