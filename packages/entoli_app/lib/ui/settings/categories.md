# The settings categories

The settings page is twenty categories, picked from a panel beside it or, below
`navBreakpoint`, from a page of their own (see "Narrow, the categories are the
page" below). The order is the `SettingsCategory` enum's, which is also where
the groupings live: a `dividerAbove` on the enum says a group ends before that
category, and the list draws a `Divider` ahead of the tile — one source of truth
for both. **Profile** is the enum's first, drawn as the card heading the list
rather than a row (see "How Settings is built" in `AGENTS.md`). The six drawn
groups: **General, Providers, On-device, LLMs, Image Generation, Voice** (the
app and the plumbing that answers a chat); **Memory, Triggers** (what a
conversation does beyond the text); **Agents, Skills, Integrations, MCP** (what
a message addresses by name, and what of the device or its servers it may
reach); **Terminal, Agent Browser** (where commands run, and the browser the
`browser_*` tools drive); **Sync, Data** (the device and all of it at once);
and **Welcome, Shortcuts, About** (the app rather than anything it does), last.

## General, Update, Terminal, On-device, Voice, Triggers

**General** is the app itself: **Appearance** — Light, Dark or
Auto, and the switch that puts the new-chat screen's command chips on it, and
the one that puts the chapter rail's button in a narrow chat's title bar; the
palette is the design rather than a setting (see "What the settings page can
change about it") — the environment, and deleting every chat. **Update** is the
app keeping itself current: shown exactly where the platform half exists —
Linux, Windows, macOS — and absent everywhere else without a word, since a
phone reaches its newest build by means the row would only stand in front of.
Two switches: Automatically update, which does the check, and Update
indicators, which shows its progress notice at the top of the app and is dead
while Automatically update is off. What the check then does is the platform
side's (see "Putting the update in place" in
`packages/entoli_app/lib/core/platform/AGENTS.md`), so the rows' own story is
one line: newer release, downloaded and put in place of this build.
**Terminal** is where commands run —
Android itself, or a Linux downloaded from the catalog under it; a category of
its own for the reason Voice is one, and drawn on every platform, where it says
that installing one is Android's. Its sections are the **Driver** picker, a
**status card**, and the default project's **Permissions** with the Sandbox
switch under them — moved there from LLMs, beside what they govern. The card is
the one place the sandbox policy is shown: the picker's options name the
environment and nothing more, and the switches elsewhere say only "Sandbox". It
reads two things, the picked driver's `Confinement` and the default project's
switch, and says one of three sentences — no support, supported but off,
enforced — and it is drawn whatever the driver. Every other sandbox control is
drawn only where `Project.sandboxed` says the project's device enforces one —
this device's picked `Confinement`, or the paired device's own answer (see
"A paired device's project, while it is open" in
`packages/entoli_app/lib/data/sync/mirroring.md`): the switch and its grants on the
Terminal, project and chat pages, and a rule's sandbox questions — what it can
write to, and network access — with what its row says of them. The phones, a
Linux guest and a Windows build without MXC support see none of them, since
none would change anything; a rule synced from a machine that
does keeps its folders and network grant when edited here, the form not asking
rather than resetting. The rules (`PermissionRulesSection`) and the Sandbox switch with its
grants (`SandboxSettings`) take the level they show, so a project's page draws
the same at its own, where each switch inherits the default project's until set.
**On-device** is the model that answers without a network — the pick, what it
runs on, and the catalog it is downloaded from; beside Terminal rather than
under LLMs, since it is a machine question rather than a question about models,
and a model loaded there appears under LLMs like any other. **Voice** asks how
you talk first (`VoiceStyle`, `ScopedRadios`): taking turns, a conversation, or
realtime, each with a line on what it does, and then shows only the models that
way uses. **The way is picked, never read off the models**: pickers whose
combination decided it left nobody able to say what the page would do, and a way
missing a model is not ready rather than another way. Realtime answers in a
voice of its own, so its speech model is labelled for what it still does,
reading messages out. **Each picker has a provider's Default**, the model it
suggests for that half (`transcriptionModel`, `speechModel`, `liveModel` on
`LlmProvider`, the light default for what talks), resolved when voice mode
starts (`voiceRecognitionSlot` and its kin in `app/voice/voice_slots.dart`) and
Automatic goes by it, like every other role's (see "The model catalog" in
`packages/entoli_app/lib/ui/widgets/AGENTS.md`). A suggestion need not be on
models.dev, which lists few voice models. **A provider's voice is picked from
its list** (`speechVoices`, `liveVoices`, the first used until one is picked,
and in place of a pick made for another provider's model: `voiceAmong`), since a
request naming none is one some refuse; it is typed only where the provider
lists none. Under the pickers are two fields that never appear together, because
each belongs to a kind of engine: which voice, for a downloaded model, and which
language, for the device's own — see "Which language it is asked in" in `packages/entoli_voice/lib/system-engines.md`. Where
Android's assistant gesture lands is a section under the same category rather
than a category of its own: what the gesture opens is voice mode, so it is the
same feature approached from the other end, and its two questions were a
category with two lines in it. Both the pickers and the downloads and that
section are drawn only where the ports say there is something to configure or to
fetch — `Voice.hasModelCatalog` and `AssistantLaunch.hasGesture` — which is why
iOS draws the mode and the language and nothing else. It keeps a file of its own
all the same, since every other file here is one subject; see "Being the
assistant". **Triggers** is drawn where the port is available — Android fires a
schedule with the app closed, macOS wakes it through launchd (both answer
`schedules` yes; see "Waking for a trigger" in `macos/AGENTS.md`), iOS delivers
the moment a notification whose turn runs at the next open (`schedules` yes too;
see "Triggers" in `ios/AGENTS.md`), Linux notifies what a trigger did but cannot
wake the process, and the page's description says which
(`ReminderAlarms.schedules` is the question) — and where the port is unavailable
it says so and offers nothing, the way a row for a missing device would. The
permission rows re-read on the way back to the app, since their answers can only
change while it is behind in the system settings the rows open. The editor page
is a route of its own; see "The trigger editor" below, and "Waking for
a trigger" in `android/AGENTS.md`.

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

## Skills, Agents, Integrations, MCP

**Skills** is the library of what the agent can be told to do by name and
**Agents** the one of what a message can address by name; see
`skills-agents.md` for both pages, their rows, editors and import/export.
**Integrations** (`integrations_settings.dart`) is what of this device the
agent may reach, offered only where the device has one
(`deviceIntegrationsProvider`); which agents use it is each agent's own, on its
page under Agents. **MCP** (`mcp_settings.dart`) is the servers every project's
chats reach, which a project's own page adds to and switches off for itself.

## Sync

**Sync** is paired devices — this device's name, the paired-device list, and the
pairing controls. A pairing never renders inline: a window and a pasted code
both move to a screen of their own that ends on a paired screen naming the
device, with Pair another device on it — see "The pairing flows as pages" in
`packages/entoli_app/lib/data/sync/AGENTS.md`. A paired device's row clicks
through to its own page (Paired device page,
`packages/entoli_app/lib/ui/settings/paired_device_page.dart`) — the record and
a rename, then both fingerprints under "Device fingerprint" and "This device"
with the explanation of the comparison they exist for. The Sync list itself
draws no fingerprint. The relay and TURN settings are screens of their own
behind two rows on the page, and Keep connected off screen is the phones' row
only — the platforms whose process freezes with the screen (a notification on
Android, a Live Activity on iOS). See
`packages/entoli_app/lib/data/sync/AGENTS.md` for the threat model and
handshake.

## Providers

**Providers** is the endpoints and their keys; see `providers.md`.

## LLMs, Memory, Data, About

**LLMs** is what a new chat is
answered by and what names it, and how long that model thinks —
`ReasoningEffort`, sent only to a model the catalog says reasons, since another
may refuse the field; a chat's settings, and the new-chat screen's, can override
it in `meta.json`, a reset beside it putting the chat back on the app's. Under
it the **Agent** — command approval mode and the classifier model, which travel
together because auto mode is unusable without one, and the standing permission
rules the agent consults before any of it — a **Turns** section — how a turn runs
and is bounded: the retry rounds, the step limit, and the Maximum response
length, a number that is a fallback for models of unknown limit or, switched on,
a cap on every reply (see "How long a reply may be" in
`packages/entoli_core/lib/agent/llm/AGENTS.md`) — and a **Compaction** section:
the Total Context window, the Auto-compact switch and share, how many tokens of
the user's own recent messages a summary keeps word for word above itself, and
the switch that elides older tool results on the way to the model with how many
newest ones stay whole. The Agent was under General until it moved beside the
model it runs. How long the model thinks and the image model's Quality are both
a `ThinkingSlider` (see `packages/entoli_app/lib/ui/widgets/AGENTS.md`).
**Memory** is what one conversation leaves the others: the two `AGENTS.md`
files every turn is read from — the user's own at the root of the data
directory and the project's in its workspace — and the ways a turn may keep
what they pull in out: imports and the
nested ones found on a read, both on by default, and the patterns that keep a
file out; the built-in projects read a note the app ships instead of any file.
Beside them the memories the app writes for itself, which the recall, extraction
and tools sub-gates and the Memory LLM steer; the profile pages edit the files —
the global page the user's own, the project page the project's, and no built-in
project's — and the memories themselves are looked at on a page the settings
draw. The two halves are "Memory" in `packages/entoli_core/lib/agent/memory/AGENTS.md`.
**Data** is all of it at once, out as one file and back — see "Backing it all
up" in `AGENTS.md` — and, on a desktop only, **Import from other tools**
(`import_page.dart`), which opens the shared `ImportPage` over the tool cards
the `ImportController`'s sources give it: it scans every source as it opens,
the review follows the ticked cards, and then the report (see
`packages/entoli_core/lib/model/import/`). A card wears what the scan found
for its source — `3 chats · 1 project` — and the review below is one group per
source, its kinds numbered — `3 chats` —, its projects and whether they take
the source folder as their project folder, so what to import is picked per
source and nothing is said twice. Once it has run the report stands alone: the
heading and the cards go. What a source could not read is a line under its
heading there, and what failed to import a line in the report: both are
`ErrorMessageText` — the chat's error red — in a `SelectionArea`, so the text
can be copied out, and there is no log beside them. **About** is the
app rather than anything it does, which is why it is last — see "What the app
is" in `about.md`.

## Welcome

**Welcome** is the tour rather than a list of sections; see `welcome.md`.

## Shortcuts

**Shortcuts** is the keyboard shortcuts, on every platform — a phone or tablet
can have a keyboard attached, and then they work there too
(`about_settings.dart`); the page lists the items that have keys, so it cannot
disagree with what answers them.

## Narrow, the categories are the page

**Narrow, the categories are the page rather than its drawer.** The page is a
`SidePanelFrame` like the chat's, with `SidePanelNarrow.page` where the chat
has `drawer`: below `navBreakpoint` the list is the whole window and a picked
category is drawn in front of it, left by the bar's back button or the back
key. That is the one place this and the chat page differ about what a panel
becomes, and the difference is what is underneath: the sidebar opens over a
conversation, which is what the user came for, while a drawer here opened over
General with the other categories behind a hamburger — the structure of the
page, reachable only by knowing it was there. So settings opens on the list,
with no menu button anywhere; the bar's leading slot is always a back button,
out of settings from the list and to the list from a category.

General is selected until something else is picked, so a wide window has it
beside the list and a narrow one has it highlighted there. `_categoryBody` is
what both layouts draw, at the same place in the frame's tree, so crossing
the breakpoint keeps the category and whatever it holds: `_category` is the
pick and `_categoryShown` whether it is in front of the list when narrow,
kept at either width, so narrowing after a pick lands on that category and
widening puts it beside the list. A named `initialCategory` opens in front of
the list; with `focus` it is the whole page and nothing else.
