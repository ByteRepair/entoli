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

**An integration is three levels, each with one job.**

- `Integration` (`integration.dart`) is the base: its `IntegrationKind`, the
  system's permission (`access`, `requestAccess`, `openSystemSettings`), the
  tools it adds to a turn (`ToolSource.tools`), its `children` and whether the
  device has what backs it (`available`).
- The domain subclass — `LocationIntegration`, `CalendarIntegration`,
  `TasksIntegration`, `ClockIntegration`, `MusicIntegration`,
  `EmailIntegration`, `MessagesIntegration`, `MessageHistoryIntegration`,
  `HealthIntegration`, one
  directory each — declares what the integration does and builds its tools
  once over that, so every platform's tool says and does the same thing. What every source shares is the domain's too: `current()`
  keeps a reading for `freshFor` (two minutes, the IP guess ten) and shares one
  in flight between a turn and its sub-agents, over the platform's `read()`;
  `DeviceLocation.placeOf` words the place, from the city, region and country
  each platform hands up.
- A platform's subclass implements the data and the permission and nothing else:
  `AppleLocation` and `AndroidLocation` in the `entoli_integrations` adapter,
  each over its own Pigeon contract, and `IpLocation` here, which is plain HTTP
  and needs no adapter.

**What a platform can do past the least is an interface, not a flag.** The
domain class declares what every platform has (a clock sets alarms and timers;
an email integration drafts) and an `abstract interface class` each thing only
some have: `ListsAlarms`, `ReadsNextAlarm`, `SearchesMusic`,
`PlaysMusicByQuery`, `ReadsEmail`, `SendsEmail`, `DraftsMessages`,
`SendsMessages`, `AnswersInvitations`, `ShowsInvitations`. The platform class implements the ones it does, and the domain
class's `tools()` matches on them (`if (this case final SendsEmail mail)`), so
a tool exists only where its call can work and nothing is asked at run time
whether it is supported.

A tool is an `IntegrationCallTool<R>`, the connectors' template over an
integration: `parse` reads the
arguments into a request through `ToolArgs` (`../connectors/tool_args.dart`, its
`ToolArgError` the message the model reads), `describe` words what it will do,
and `perform` does it, its answer JSON-encoded unless it is already text. Set
`changes` and the call goes through the approval gate with the description as
its banner. Times cross as `wireTime`, ISO 8601 local with its offset, so the
model need not know the device's zone. A tool that only reads and takes nothing is an
`IntegrationReadTool`. The banner words its moments as the rest of the app
does (`model/date_words.dart`); the JSON the model reads keeps `wireTime`.
An integration no system permission stands in front of mixes in
`NeedsNoPermission`.

**Text other people wrote is marked untrusted.** An event's title, an email, a
message or a shared file can carry a prompt injection as a web page can, so a
tool's result is marked as one is (see "Untrusted text" in
`packages/entoli_core/lib/agent/AGENTS.md`). `ToolAnswer` (`../connectors/tool_answer.dart`)
decides it: a string is the app's own words, anything else is the device's data,
and text out of a file is `ToolAnswer.quoting`. Only an integration that is
`trusted` (the clock, the location) goes unmarked. The permission classifier is
handed a change's description with its arguments, as `untrusted_description`,
since `{"id": …}` names nothing.

**A saved event is read back.** `calendar_save_event` answers with
`CalendarIntegration.event`, not the object it saved, and names what the store
did not keep; on Apple `event` opens a fresh `EKEventStore`, the app's own
holding its events in memory. A repeating event is not, its id not always naming
the occurrence changed. It cannot catch an account's sync putting the old event
back later, so a change to a calendar that syncs after the save (`syncsLater`)
says that it may.

`IntegrationKind` is held apart from the class because an agent's file reaches
devices with no implementation: `catalog.dart` lists every kind the build knows,
and the editor writes its list against that, not against this device.

An integration reaches the offer among `ToolOffer.connectors`, typed
`ToolSource`; see "Connectors" for why.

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

A device has one implementation of a kind. Where the platform has its own source
the core's fallback is not bound beside it (`deviceIntegrations()` in the
adapter): the agent is never handed a guess where a fix was there to be had. The
location is CoreLocation on iOS and macOS, `LocationManager` on Android, and
ipinfo.io's guess from the IP address on Linux and Windows, marked
`approximate`.

The location is the only one with a fallback. Every other integration exists
on a platform only where the platform has an API for it, and is not listed
where it has none:

- **Calendar**: EventKit on iOS and macOS, `CalendarContract` on Android,
  Evolution Data Server over D-Bus on Linux. **Tasks** under it: EventKit's
  reminders, and Evolution's task lists; Android has no tasks provider.
  **Invitations**: Android answers one for the user (`calendar_respond`). On
  iOS `calendar_open_invitation` opens the system's event sheet, where the
  user answers, EventKit's participant status being read-only. macOS has no
  such sheet, and iCalendar's `PARTSTAT` reaches the organizer only where the
  server does the scheduling, so the rest have neither tool.
- **Clock**: AlarmKit on iOS, which lists and cancels what Entoli set; the
  Clock app's intents on Android, which can say only when the next alarm
  rings. The desktops have no alarm API.
- **Music**: the Music app over Apple Events on macOS (its songs and
  playlists searched), MediaPlayer on iOS (the library searched), whatever
  app is playing on Android through its media session (notification access;
  played by name through the play-from-search intent), MPRIS on Linux (its
  playlists searched), and the Global System Media Transport Controls on
  Windows (whichever app has a media session; no library is shared, so
  nothing is searched or played by name).
- **Email**: Mail over Apple Events on macOS, which reads, drafts and sends;
  the compose sheet on iOS and the compose intent on Android, which draft;
  the user's account over IMAP and SMTP on Linux and Windows, which reads,
  files drafts in the Drafts folder and sends.
- **Messages**: Messages over Apple Events on macOS, which lists the
  conversations and sends, with **Read Message History** under it reading
  `chat.db`; the compose sheet on iOS and the SMS intent on Android, which
  draft.
- **Health**: Health Connect on Android, HealthKit on iOS, one contract
  for both. Neither desktop has a health store an app can reach.
- **External Files**: folders picked from the system's file picker on iOS
  and Android, which is where every cloud provider on a phone hands its
  files over (iCloud Drive, Google Drive, Dropbox, Nextcloud), so one picker
  reaches them all with no account of ours. The desktops have none and need
  none: their providers sync to ordinary folders, which a work folder grants.

Where a platform has no source of its own for the calendar (Windows), the
user's account over CalDAV stands in, its task lists as Tasks. Evolution's
calendar and a CalDAV server's are one class, `IcalCalendar` in the adapter,
over the books of an `IcalBooks`.

`available()` is how a device without the service is left out: Linux without
Evolution, a phone with no mail app or that cannot text, an Android with no
clock app. `DeviceIntegrations.states()` skips an integration that is not, and
its children with it.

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

An integration that reaches an account rather than a system service declares
what the user fills in: `Integration.fields`, each an `IntegrationField` over
a `Setting` of the settings schema (`model/settings/setting.dart`), so a field
is a key and a codec like every other setting, plus the words the form asks
with. Settings > Integrations draws a pencil beside the switch of every
integration with fields, and the form is built from them: a text box for text
and numbers, hidden for a `secret` field, a list for an enum (named by
`FieldChoice.label` where the enum has one).

What was filled in is kept by `DeviceIntegrations` in `integrations.json`
under `settings`, by integration id, but a secret field, which goes to
`AppSecrets` (`integration-secrets`, keyed `<id>.<field>`) — out of backups
either way, being this device's account. It is handed to the integration as
its `settings`, secrets merged back in, before anything is asked of it and
again on each save. Saving first calls `checkSettings`, which signs in, so
what does not work is said in the form and nothing is kept.

A field may also be a list of folders (`FolderListField`,
`picked_folders.dart`), which the form fills from the picker the field
carries (`PicksFolders`) rather than from typing: a row per folder, drawn in the error colour where it no longer opens,
an X that removes it, and Add folder. A folder that stops opening — moved,
deleted, its provider's app removed — is the user's to remove and pick again;
nothing repairs it. Each is a `PickedFolder`, the name it is shown and
addressed by (`Name (2)` where it is taken) and the platform's handle, which
only the platform reads.

`NeedsSettings` is the access of such an integration: `unset` until every
field it needs is filled, then granted, with no system prompt. Switching an
unset integration on, from the page or from an agent's request, opens its
form first (`switchOnWithSetup`), and a form closed unsaved leaves it off.

## Health

`HealthIntegration` is the tools and the store's interface; what each type
means is `health_data.dart`, and a type is an object that acts for itself.
`HealthType` is sealed: a `TotalType` (steps, water) reads as one sum per
local day, the store deduplicating what two sources both counted, since raw
step samples from a watch and a phone add up to double; a `SampledType` reads
as each entry, the newest 300 — a `MeasuredType`, blood pressure, sleep and
workouts. Each type parses what `health_log` is given into its own
`HealthEntry` (`Measurement`, `BloodPressure`, `Amount`, `Sleep`, `Workout`),
and each entry words its approval banner and the JSON the model reads, so
the tools are a line each and adding a type touches one class. Every type
has one unit (kg, kcal, mmol/L…) so the model never converts, and the sleep
stages and workout activities are enums both platforms map to (Apple's
"core" sleep is Health Connect's light; an activity neither names is
`other`). The types read through `HealthStore`, an interface the
integration implements, so they need not import it. Its answers are numbers
and the app's own words, so it is `trusted`.

HealthKit never says whether reading was allowed: a refused type reads as
empty, and access is granted once its sheet has been shown. Health Connect
says, and a read it refused is the model's error. The skill tells the model
that no data is not proof of none.

## External Files

`ExternalFilesIntegration` is the domain: its one field is the folders, and
it is `unset` until one is picked. The agent names a file by its folder's
name and the path inside it, `iCloud Drive/Notes/todo.md`; a path with `.`
or `..` is refused, and a folder that no longer opens is not there at all.
A platform implements the picker and four calls on a path — `opens`,
`list`, `copyOut` and `copyIn` — and throws `NothingAt` where a path names
nothing. Reading, searching and writing text are built here over those, so
both phones mean the same by each tool.

The tools: `external_files_list`, `external_files_search` (by name, a
breadth-first walk that stops after 500 folders, since a provider lists one
folder per call and may be slow), `external_files_read` (text up to 256 KB),
`external_files_write`, and `external_files_fetch` and `external_files_put`,
which copy a file between a shared folder and the turn's workspaces. Neither
phone's shell can see a picked folder, so a copy in the workspace is how
`bash` and the file tools work on one; and a copy goes only to and from the
workspaces, so nothing else on the device reaches a shared folder. Writing and
putting are gated; fetching only writes the workspace, which is the agent's
already. Read and write go through a temporary file, so a platform copies
files and never hands their bytes over its channel.

A copy goes where `realPath` says, so a link the agent made in its workspace
cannot point one elsewhere, and a fetch to a folder lands inside it.

Those tools need the turn's paths, which is what `IntegrationTurnTool` is:
the call tool's template with the turn handed to its work. Every other
integration tool is an `IntegrationCallTool`, which needs nothing of the
turn.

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
`IntegrationTool`'s `offered`: the anonymous built-in does, since where the user
is, is who they are. Sub-agents get the parent turn's integrations. The local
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
