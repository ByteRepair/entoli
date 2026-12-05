# Integrations

What of the device the agent may reach: today the location. Settings >
Integrations has one switch per integration the device implements, and each
agent's editor one switch per integration the build knows.

## The classes

**An integration is three levels, each with one job.**

- `Integration` (`integration.dart`) is the base: its `IntegrationKind`, the
  system's permission (`access`, `requestAccess`, `openSystemSettings`) and the
  tools it adds to a turn (`ToolSource.tools`).
- The domain subclass — `LocationIntegration` — declares what the integration
  does and builds its tools once over that, so every platform's tool says and
  does the same thing. What every source shares is the domain's too: `current()`
  keeps a reading for `freshFor` (two minutes, the IP guess ten) and shares one
  in flight between a turn and its sub-agents, over the platform's `read()`;
  `DeviceLocation.placeOf` words the place, from the city, region and country
  each platform hands up.
- A platform's subclass implements the data and the permission and nothing else:
  `AppleLocation` and `AndroidLocation` in the `entoli_integrations` adapter,
  each over its own Pigeon contract, and `IpLocation` here, which is plain HTTP
  and needs no adapter.

`IntegrationKind` is held apart from the class because an agent's file reaches
devices with no implementation: `catalog.dart` lists every kind the build knows,
and the editor writes its list against that, not against this device.

`ToolOffer.integrations` is typed `ToolSource`, an interface in
`agent_tool.dart`, rather than `Integration`: `Integration` builds tools over a
`ToolOffer`, so naming it there would make the two files import each other. The
registry appends each source's tools after its own list.

## One source per device

A device has one implementation of a kind. Where the platform has its own source
the core's fallback is not bound beside it (`deviceIntegrations()` in the
adapter): the agent is never handed a guess where a fix was there to be had. The
location is CoreLocation on iOS and macOS, `LocationManager` on Android, and
ipinfo.io's guess from the IP address on Linux and Windows, marked
`approximate`.

## Switched on, and granted

`DeviceIntegrations` is the device's list and its switches,
`<dataDir>/integrations.json`, read once and kept, this being its only writer —
one of `AppConfig.machineLocalFiles`, so a backup leaves it out and a restore
leaves it in place, and sync never carries it. A turn is handed an integration
only where the switch is on **and** the system says granted, read once at the
turn's head (`live()`, the `IntegrationState`s that are `live`; the settings
page draws the same states): the permission may have been granted for another
reason, and taken back in the system's settings since. Switching on asks the
system where it has not been asked and stays off unless granted; a refusal the
system will not ask about again is the page's to explain, with a way to the
system's settings. The page reads the rows again when the app comes back to the
foreground.

Android cannot say "denied for good" without asking, so `access()` answers
`notAsked` for anything not granted, and the answer to a request tells: a first
refusal is still askable, a second is `denied`.

## Per agent

An integration's tools are granted by the integration's id (`location`), all at
once, through the same `tools:` list as every other tool, and are on for an
agent with no list: switching one on for the device is the consent, and the user
expects it to work. `AgentToolPicks.defaults` holds every kind, so an editor
that writes a list for some other change keeps the integration on. An agent
whose list predates the integration would never see it, so switching one on adds
its id to every list in every project that lacks it (`AgentFiles.addTool`); a
list that already names it is the user's and is left alone, and switching off
writes nothing, the device's switch being what gates the tool.

Reading is not gated. A tool that changes something — none yet — goes through
the turn's `ApprovalGate` like any other write.

A project takes them away with `AgentCapability.integrations`, which flows into
`AgentCapabilities.integrations` like every other capability and gates each
`IntegrationTool`'s `offered`: the anonymous built-in does, since where the user
is, is who they are. Sub-agents get the parent turn's integrations. The local
model's warm-up builds its offer with none, so a turn with an integration misses
the warmed prefix.
