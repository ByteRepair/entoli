# The classes

The detail behind "The classes" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md` — the three levels an
integration has, the interfaces for what only some platforms do, the call tool
and its untrusted marking, and the read-back after a calendar save. Read it
when changing an integration class or its tools.

## The classes

**An integration is three levels, each with one job.**

- `Integration` (`integration.dart`) is the base: its `IntegrationKind`, the
  system's permission (`access`, `requestAccess`, `openSystemSettings`), the
  tools it adds to a turn (`ToolSource.tools`), its `children` and whether the
  device has what backs it (`available`).
- The domain subclass — `LocationIntegration`, `CalendarIntegration`,
  `TasksIntegration`, `ClockIntegration`, `MusicIntegration`,
  `EmailIntegration`, `MessagesIntegration`, `MessageHistoryIntegration`,
  `HealthIntegration`, `ExternalFilesIntegration`, one directory each —
  declares what the integration does and builds its tools once over that, so
  every platform's tool says and does the same thing. What every source shares
  is the domain's too: `LocationIntegration.current()` keeps a reading for
  `freshFor` (two minutes, the IP guess ten) and shares one in flight between a
  turn and its sub-agents, over the platform's `read()`;
  `DeviceLocation.placeOf` words the place, from the city, region and country
  each platform hands up.
- A platform's subclass implements the data and the permission and nothing
  else: `AppleLocation` and `AndroidLocation` in the `entoli_integrations`
  adapter, each over its own Pigeon contract, and `IpLocation` here, which is
  plain HTTP and needs no adapter.

**What a platform can do past the least is an interface, not a flag.** The
domain class declares what every platform has (a clock sets alarms and timers;
an email integration drafts) and an `abstract interface class` each thing only
some have: `ListsAlarms`, `ReadsNextAlarm`, `SearchesMusic`,
`PlaysMusicByQuery`, `ReadsEmail`, `SendsEmail`, `DraftsMessages`,
`SendsMessages`, `AnswersInvitations`, `ShowsInvitations`. The platform class
implements the ones it does, and the domain class's `tools()` matches on them
(`if (this case final SendsEmail mail)`), so a tool exists only where its call
can work and nothing is asked at run time whether it is supported.

A tool is an `IntegrationCallTool<R>`, the connectors' template over an
integration: `parse` reads the arguments into a request through `ToolArgs`
(`../connectors/tool_args.dart`, its `ToolArgError` the message the model
reads), `describe` words what it will do, and `perform` does it, its answer
JSON-encoded unless it is already text. Set `changes` and the call goes
through the approval gate with the description as its banner. Times cross as
`wireTime`, ISO 8601 local with its offset, so the model need not know the
device's zone. A tool that only reads and takes nothing is an
`IntegrationReadTool`. The banner words its moments as the rest of the app
does (`model/date_words.dart`); the JSON the model reads keeps `wireTime`. An
integration no system permission stands in front of mixes in
`NeedsNoPermission`.

**Text other people wrote is marked untrusted.** An event's title, an email, a
message or a shared file can carry a prompt injection as a web page can, so a
tool's result is marked as one is (see "Untrusted text" in
`packages/entoli_core/lib/agent/AGENTS.md`). `ToolAnswer`
(`../connectors/tool_answer.dart`) decides it: a string is the app's own
words, anything else is the device's data, and text out of a file is
`ToolAnswer.quoting`. Only an integration that is `trusted` (the clock, the
location, health) goes unmarked. The permission classifier is handed a
change's description with its arguments, as `untrusted_description`, since
`{"id": …}` names nothing.

**A saved event is read back.** `calendar_save_event` answers with
`CalendarIntegration.event`, not the object it saved, and names what the store
did not keep; on Apple `event` opens a fresh `EKEventStore`, the app's own
holding its events in memory. A repeating event is not, its id not always
naming the occurrence changed. It cannot catch an account's sync putting the
old event back later, so a change to a calendar that syncs after the save
(`syncsLater`) says that it may.

`IntegrationKind` is held apart from the class because an agent's file reaches
devices with no implementation: `catalog.dart` lists every kind the build
knows, and the editor writes its list against that, not against this device.

An integration reaches the offer among `ToolOffer.connectors`, typed
`ToolSource`; see "Connectors" for why.
