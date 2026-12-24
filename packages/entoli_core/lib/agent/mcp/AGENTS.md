# MCP servers

A server the user adds under Settings > MCP servers gives the agent tools of
its own over the Model Context Protocol. It is a connector (see "Connectors"
in `packages/entoli_core/lib/agent/connectors/AGENTS.md`): granted by an id, behind a
skill, gated like any call that changes something.

## One standard, behind an interface

Entoli speaks MCP 2026-07-28 and MCP 2025-06-18: the stateless revision it
prefers, and the handshake-based one before it for servers that do not yet
speak 2026. What the rest of the app uses is `McpSession`
(`protocol/mcp_session.dart`): discovery, the lists, a call, a prompt, a read,
the changes. `McpProtocol` opens one over a transport, and `mcpProtocols`
lists the protocols this build speaks, `Mcp2026Protocol` then
`Mcp2025Protocol`. A later revision is another `McpProtocol` beside it, and
nothing above the session changes.

What the 2026 handler does that a reader of the code may not expect:

- **Every request carries the client.** `params._meta` holds the protocol
  version, the client's capabilities and its info; `server/discover` is the
  one question asked before anything else, and its answer is the
  `McpDiscovery` the connection keeps.
- **A server asks mid-call by answering.** An `input_required` result names
  what it wants (`inputRequests`) and a `requestState`; the call is sent again
  with the answers and the state echoed, up to eight rounds. Elicitation is
  the one input this client answers, and it declares the capability only
  where there is someone to ask (an `McpAsker`): an unattended turn, a
  scheduled one, says nothing, so a server does not ask what nobody will see.
- **Lists are cached for their `ttlMs`** and listed a page at a time, at most
  a hundred.
- **HTTP names the request in its headers.** `Mcp-Method`, `Mcp-Name`, and a
  `Mcp-Param-*` for each argument a tool's schema marks `x-mcp-header`. A tool
  whose marks break the rules (not reached through `properties` alone, not a
  string, integer or boolean, a name that is not a token or repeats ignoring
  case) is left out rather than called wrongly: `McpInvalidTool`.

The 2025 session shares the lists, calls, prompts and reads with the 2026 one
(`McpSessionBase`), but begins with `initialize` and
`notifications/initialized`, verifies the `2025-06-18` version the server
answers, and leaves its params bare: no `_meta`, no request-name headers, no
elicitation capability and no list-change subscription. Its lists have no
`ttlMs`, so they are read fresh, and a turn with its skill loaded lists its
tools again in the background. Its HTTP transport carries the `Mcp-Session-Id` the
server assigns and cancels with a `notifications/cancelled`, a closed stream
not being a cancellation in that version. A ping a local server sends is
answered, as that version requires. A session the server has forgotten (a
404 answer to that id, or a local program that has been started again) is begun
again by the session itself and the request sent once more.

`McpNegotiator` finds the version: it asks in each, in order, over one
transport, so a local program is started once. What sends it on to the next is
an `McpVerdict` of refused: any JSON-RPC error, any 4xx but a timeout or a
rate limit, and no answer at all, as the specification's dual-era rules have
it, since older servers refuse a request sent before `initialize` each in their
own way (the Python SDK with -32602). Anything else is the connection's own
failure. Each `McpProtocol` judges its own handshake (`verdictOn`): an error
only a 2026 server gives is final, since the specification has such a server
asked in no older version.

- **Silence is not a refusal.** A silent server may only be slow to start, as
  `npx` downloading is, so after ten seconds it is asked in the next version
  while the first question stays open, and whichever is answered counts. The
  specification asks for "a reasonable timeout" and names none. One that never
  answers fails after about seventy seconds.
- **`initialize` is asked alone** (`McpProtocol.opensAlone`): nothing may follow
  it until it is answered, and it commits a program to the older version. So
  where the newer version is answered late, after `initialize` was sent, the
  program is started over and asked in the newer one only.
- **A program upset by the first question** refuses the next too, or ended, so
  `McpTransport.restart` gives that version a program nothing was asked of. One
  that names the versions it speaks is not upset, and is not started over.

`McpVersionMemory` keeps the version of a server that the usual order is slow to
find (`<dataDir>/mcp_versions.json`): an older one that refused the newer, or
one that speaks the newer but is slow to start, which would be started over at
every connection. An older one whose newer was only met with silence is not
kept. A version kept is asked first and alone, the others following only where
it is refused. It is a hint that must not outlive an update, since an updated
server may go on answering the old version: the entry goes when the server gives
another version of itself, when its configuration or the app's version changes,
when a connection begun with it fails, and after a week.

The user may name the version on the server's page
(`McpServerConfig.protocolVersion`), which is then the only one asked
(`McpNegotiator.speaking`). One this build does not know is found out instead.

The transports (`transport/`) are HTTP, with SSE where the server streams,
and stdio, newline-delimited JSON to a program this machine runs, which is
closed by closing its input, then SIGTERM, then SIGKILL two seconds on.

## The servers

`McpServerConfig` (`model/mcp_server_config.dart`) is one server: a
`RemoteMcpServer` (a URL, header names, a client id of the user's) or a
`LocalMcpServer` (a command, its arguments, variable names, a directory). Its
name is what the agent knows it by, lowercase letters, digits and dashes;
`mcp:<name>` is its grant and `mcp-<name>` its skill. What a header or a
variable holds is a secret, in the secret store under the server's id, never
in the settings file.

The list is the `mcpServers` setting, at the app's level and a project's.
`McpServers.configuredFor` is what a project reaches: the app's, less those it
switched off (`mcpServersOff`) and those its own replace by name, then its
own. Both are `thisDevice`: a server is this machine's, as its commands are.

A local server's program runs in the device's `CliGuest`, where the CLI
providers' programs do (see "A program in the model's place" in
`packages/entoli_app/lib/data/builtin/llm/AGENTS.md`): this machine on a
desktop, the app's Linux under proot on Android and in the emulator on iOS. On a
phone it needs a Linux installed and what its command uses in it (`npx` wants
`nodejs` and `npm`), and with no directory of its own it starts in the cache's
`mcp/`, the one folder shared with it on Android. It stops with the app: iOS
suspends it off screen. `McpTransports.runsLocal` is false only on a build with
no guest, an Android APK without proot.

`McpServers` keeps one `McpConnection` per server for as long as its
configuration stays as it is: a changed one is closed and opened again. A
connection connects on first use, once however many ask at the same moment,
and says where it stands as an `McpStatus`, which the settings rows draw.

## A server in a turn

`McpServers.forTurn` gives the turn an `McpServer` for each server it
reaches, where the turn's capabilities include MCP (the anonymous project's
do not). Each is a connector behind its own skill, built in memory
(`skillDocument`) and never written anywhere: the model sees the skill in its
list and nothing of the server until it loads it. Loading it connects
(`prepare`), and the server's instructions come back as a note, labelled as
the server's. A server nobody loads costs a turn nothing.

Its tools are `McpTool`s, named `mcp__<server>__<tool>` with anything a
provider would refuse replaced and a name too long cut and kept apart by a
hash. Their descriptions and schemas reach the model as the server wrote
them: `appWorded` is false, so the app's own markup is not read into them.

- **Granted by the agent's file.** Switching a server on writes `mcp:<name>`
  into every agent's `tools:` list (`AgentGrants`), which is how integrations
  are granted too, and the agent editor has a switch per server.
- **An agent that only reads gets what reads.** An agent granted
  `bash(readonly)`, as Explore is, is a `_LookingAgent`, and is offered only
  the tools a server marks `readOnlyHint`.
- **Gated like any change.** A tool not marked read-only goes through the
  approval gate, the classifier hearing the server, the tool, its description
  and its annotations as untrusted claims. There is no prompt forced on every
  call: auto mode decides as it does for an integration.
- **Whatever comes back is untrusted**, and an `isError` result is a failed
  call.

Where the server lists resources, two more tools list and read them.

## Asking the user

A form or a page a server asks for mid-call is put to the user as the turn's
question card (`TurnMcpAsker`), naming the server. A form is a question per
field, each with Decline, a value the server's schema refuses asked again up
to three times. A page's URL is shown whole and opened only on the user's
yes.

## Prompts

A server's prompts are the user's, not the model's: `/server:prompt words`
at the start of a message. `McpServerPrompts` fetches it as the message is
sent, the words bound to the prompt's arguments in the order it declares
them, a word each and the last taking the rest. What came back is kept on the
message as an `McpPromptPart`, and the model reads it in place of what was
typed. Kept rather than fetched again at each reading, unlike a skill's body,
because it is the server's text, to change or to lose. A prompt the server
would not give is said to the user rather than sent (`UnsentPrompt`). Settings
> Skills lists them read-only, since they go with their server.

## Signing in

A remote server that answers 401 is signed in to with OAuth, in the user's
browser (`auth/`): its protected-resource metadata, then its authorization
server's, which must offer S256. The client is, in order, the one the user
typed in the server's form, Entoli's client document where the server takes
one (`https://mcp.entoli.byterepair.io/oauth/client.json`), or one
registered on the spot. That document's one source is
`tool/mcp/oauth-client.json`: `ByteRepair/entoli-mcp` holds only a workflow
that reads it from this repository at the latest release, daily, and deploys
it to Pages, so it names the ports released apps listen on. A change to it is
live once a release carries it, or sooner by running that workflow with a
ref. The redirect is
a loopback port of three fixed ones, the document naming all three. The
`resource` parameter names the server, the issuer is checked, and the tokens
are kept in the secret store under `<server>.oauth`, renewed one request at a
time. A 403 asking for more scope is a sign-in again.

## The agent adding one

`mcp-customization` (`agent/tools/mcp_customization_tools.dart`) gives the
agent `mcp_list`, `mcp_add` and `mcp_delete`, through `McpServerEditor`,
which `main` binds over the lists Settings edits (`AgentMcpEditor`), so a
server it adds is one the page shows and is granted to every agent the same
way. Adding and removing go through the approval gate like any change; a
local server is refused where the device runs none. No secret's value
passes through the model: `mcp_add` takes the names of headers or
variables, and where some hold no value, or the server wants a sign-in, its
result carries an `entoli.mcpSetup` card naming them and the turn ends.

The card is the app's, not the skill's, so its values never touch the log or
`sm.json`: they go from the field to `TranscriptHost.saveMcpSetup`. Where
the chat runs here that is `McpSetups`, the secret store and the vault; on a
mirror it is a `mcpSetup` sync message to the chat's device, which keeps them
the same way. A sign-in on a mirror runs in the mirror's browser and hands
the tokens over in that message, the one way a sign-in crosses devices. A
chat whose device is away, and a shared chat, take nothing.

## What travels

A backup carries the servers with the settings files, and their headers and
variables where Settings > Data > Include MCP server secrets is on. Sync
carries the app's remote servers with their headers where Settings > Sync >
Sync remote MCP servers is on, on both devices: one that does not sync them
keeps its own, and is not read as having removed the other's
(`SyncedMcpServers.sharedBy`). A sign-in travels only from a mirror's setup card to the chat's device
("The agent adding one"); otherwise each device signs in itself.
