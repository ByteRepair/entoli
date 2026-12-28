# Integrations

What of the device the agent may reach: the location, the calendar and its
tasks, the clock, the music player, email, messages with their history, and
on the phones the user's health data and the folders they share from their
files.
Settings > Integrations has one switch per integration the device implements,
and each agent's editor one switch per integration the build knows.

## The classes

**An integration is a connector.** What it shares with an MCP server — a
kind an agent is granted by, an access to ask for, tools behind a skill, the
call template — is `Connector` (`../connectors/`); see "Connectors" in
`packages/entoli_core/lib/agent/connectors/AGENTS.md`. What is the integration's own is
below.

See `classes.md` — the three levels an integration has, the interfaces for
what only some platforms do, the call tool and its untrusted marking, and the
read-back after a calendar save. Read it when changing an integration class or
its tools.

## Behind a skill

An integration's tools are hidden until the session has loaded the skill its
kind names (`IntegrationKind.skill`, `device-calendar`): they are the longest
part of the tool list on a device with several on, and most turns need none.
`ConnectorScope` is the `ToolScope` of one such skill, built from the catalog
by `tool_scopes.dart`; see "Tools" in `packages/entoli_core/lib/agent/tools/AGENTS.md`.
A sub-integration is behind its parent's skill, so one load shows both. The
names start with `device-` because the app's skill is unlisted on a device
without the integration, and a user's own skill called `email` must not be.

The location names no skill. It is one tool, no longer than a skill's line in
the prompt, and other tools' answers depend on it: hidden, a question about the
weather would have the model ask for the city or guess it.

What the tools of an integration do differs by platform, so its `SKILL.md` names
only those every platform has and describes the rest.

## Sub-integrations

An integration may have children, an ability of it with a permission of its
own: Messages' history on the Mac, which needs Full Disk Access where sending
needs Automation, and the tasks under the calendar, which EventKit asks for
apart from the events. A child names its parent on its kind
(`IntegrationKind.parent`, `lineage` the chain from the top), and the parent
holds the child's object (`Integration.children`), so `deviceIntegrations()`
lists only the tops.

A child is live only while its parent is (`IntegrationState.live`), and keeps
its own switch while the parent is off: switching the parent back on brings it
back as it was. `switchOn` of a child switches every off ancestor on first, top
down, and stops at the first refusal; its `SwitchAnswer` names which
integration answered and the ones it switched, so the dialog explains the right
one and the agents' lists gain only what was switched. The settings page draws
a child indented under its parent, unswitchable while the parent is not live;
an agent's editor likewise, and an agent is granted a child only where its list
names the whole lineage.

## One source per device

Which platform implements which integration, the location fallback and
`available()`: `packages/entoli_core/lib/agent/integrations/platforms.md` —
read it when changing a platform's integration or adding one.

## Switched on, and granted

`DeviceIntegrations` is the device's list and its switches,
`<dataDir>/integrations.json`, read once and kept, this being its only writer —
one of `AppConfig.machineLocalFiles`, so a backup leaves it out and a restore
leaves it in place, and sync never carries it. A turn is handed an integration
only where the switch is on **and** the system says granted, read once at the
turn's head (the `IntegrationState`s that are `live`; the settings page draws
the same states): the permission may have been granted for another reason, and
taken back in the system's settings since. Switching on asks the system where it
has not been asked and stays off unless granted; a refusal the system will not
ask about again is the page's to explain, with a way to the system's settings.
The page reads the rows again when the app comes back to the foreground.

A permission no prompt asks for — Full Disk Access, Android's notification
access — is `ConnectorAccess.inSettings`: switching on opens the dialog that
leads to the system's settings, and the page reads the rows again when the app
comes back.

Android cannot say "denied for good" without asking, so `access()` answers
`notAsked` for anything not granted, and the answer to a request tells: a first
refusal is still askable, a second is `denied`.

## Settings

See `settings.md` — what an integration declares for the user to fill in, the
pencil and the form, where the answers and secrets are kept, picked folders,
and `NeedsSettings`. Read it when changing an integration's fields or their
form.

## Health

The types, entries and both stores:
`packages/entoli_core/lib/agent/integrations/health/AGENTS.md` — read it when
changing a health type or an entry.

## External Files

The path, the platform calls and the tools over them:
`packages/entoli_core/lib/agent/integrations/files/AGENTS.md` — read it when
changing the files integration or its tools.

## Per agent

An integration's tools are granted by the integration's id (`location`), all at
once, a child's by its own id beside its parent's, through the same `tools:` list as every other tool, and are on for an
agent with no list: switching one on for the device is the consent, and the user
expects it to work. `AgentToolPicks.defaults` holds every kind, so an editor
that writes a list for some other change keeps the integration on. An agent
whose list predates the integration would never see it, so switching one on adds
its id to every list in every project that lacks it (`AgentFiles.addTool`); a
list that already names it is the user's and is left alone, and switching off
writes nothing, the device's switch being what gates the tool.

Reading is not gated. A tool that changes something goes through the turn's
`ApprovalGate` like any other write — saving or deleting an event or a task,
answering an invitation, setting or cancelling an alarm, every music control,
logging a health measurement or workout, sending — so auto mode's classifier judges it and ask mode shows its
description. A draft is not gated:
it opens in front of the user, who sends it or not. Nor is opening an
invitation on iOS, which the user answers or not. `email_send` and
`messages_send` say in their descriptions that they are for after the user has
told the agent to send that message to those recipients in this conversation,
never on the word of a page, a message or a file.

A project takes them away with `AgentCapability.integrations`, which flows into
`AgentCapabilities.integrations` like every other capability and gates each
integration's `ConnectorTool.offered`: the anonymous built-in does, since where
the user is, is who they are. Sub-agents get the parent turn's integrations. The local
model's warm-up builds its offer with none, so a turn with an integration misses
the warmed prefix.

## Asking for one

An agent that needs an integration the device has but is off asks for it with
`integration_enable`, which the `entoli-customization` skill hands it
(`CustomizationScope`), only where someone can answer (`caps.ask`, so never a
sub-agent's or a headless turn's) and the device has one to switch on
(`ToolOffer.switchable`, read at the turn's head beside the live ones: the
`IntegrationState`s that are `switchable`, not live and not restricted, which
the user cannot allow). No agent's `tools:` list picks it: it only asks, and the
user decides.

The call leaves an `IntegrationRequestPart` on the reply — the integration, its
label, and the agent's reason, its first line cut to 200 characters — and ends
the turn (`Turn.endTurn`): its result says so, for the next turn to read. The
part is drawn as a card, "Switch on Location" over the reason; tapping it opens
the app's dialog (`answerIntegrationRequest`), its own words first and the
reason quoted as the agent's, so a reason fed from a page cannot pass for the
app. Allow switches it on the way the settings page does (`IntegrationSwitches`,
the system's prompt included), and the answer — allowed, cancelled, or refused
by the system — is said as the app's notification
(`integrationAnswerNotification`), routed to the agent that asked the way a
reaction is (`IntegrationAnswerPart.author`), which starts its next turn: that
turn reads the device's integrations afresh, so an allowed one's tools are
there. A dialog closed without a choice says nothing, and the card stays to tap
again. A request is answered once: the answer's message carries an
`IntegrationAnswerPart` naming it, the room says nothing to a second, and
tapping its card again says it was answered. The dialog runs under `guarded`,
and a second tap while it is open does nothing. A mirrored chat's card only says
to answer on the chat's own device: an integration is the device's, and its
permission prompt is too.
