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

**General** is the app itself — Appearance, the environment and deleting every
chat; **Update** keeps the app current where the platform half exists (Linux,
Windows, macOS) with its two switches; **Terminal** is where commands run, its
Driver picker, the status card that is the one place the sandbox policy is
shown, and the default project's Permissions with the Sandbox switch and its
grants — the whole of all three is in `categories-general-terminal.md`.

**On-device** is the model that answers without a network — a machine question,
which is why it is beside Terminal rather than under LLMs; **Voice** asks how
you talk first and then shows only the models that way uses, with the
assistant-gesture section under it — both are in
`categories-on-device-voice.md`.

**Triggers** is drawn where the port is available and says which platforms can
wake for a fire; its editor page and everything the editor holds are in
`categories-triggers.md`.

## The trigger editor

`TriggerEditorPage` (`trigger_settings.dart`), over a `TriggerDraft`
(`packages/entoli_app/lib/app/settings/triggers.dart`): what either holds, the
`PromptField` the prompt is read in, and Temporary chat's Default are in
`categories-triggers.md`, under "The trigger editor".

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

**LLMs** is what a new chat is answered by and how long that model thinks, with
the Agent, Turns and Compaction sections under it; **Memory** is the two
`AGENTS.md` files every turn is read from and the memories the app writes for
itself; **Data** is all of it out as one file and back, and the desktop's
Import from other tools — the whole of all three is in
`categories-llms-memory-data.md`. **About** is the app rather than anything it
does, which is why it is last — see "What the app is" in `about.md`.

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
beside the list and a narrow one has it highlighted there. The category body is
the frame's `child`, at the same place in the tree in every mode, so crossing
the breakpoint keeps the category and whatever it holds: `_category` is the
pick and `_categoryShown` whether it is in front of the list when narrow,
kept at either width, so narrowing after a pick lands on that category and
widening puts it beside the list. A named `initialCategory` opens in front of
the list; with `focus` it is the whole page and nothing else.
