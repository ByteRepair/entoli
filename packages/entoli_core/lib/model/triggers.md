# Triggers

See `AGENTS.md` for the section index.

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

## The layers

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

## The agent's own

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

## Who a fire addresses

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

## What a fire says

The kind words its reason ("schedule: <the moment>", "file <path>
changed"), and the reason rides in the prompt the runner sends — a line
below what was set, so the log says why a turn started. The completion
notification words the outcome as it always did, "Ran late" where catch-up
found it so. The completion notification's tap is the chat the turn ran in,
whatever the target; a same-chat trigger's completion is the conversation
itself, and the notification is where it answers for a turn that finished
unwatched.
