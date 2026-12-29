# MCP protocol

The detail behind "One standard, behind an interface" in
`packages/entoli_core/lib/agent/mcp/AGENTS.md`: what each revision does beyond
the session interface, how one is agreed on and how it is remembered. Read it
when changing a protocol revision, `McpNegotiator` or `McpVersionMemory`.

## The 2026 handler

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
- **Lists are cached for their `ttlMs`** and read a page at a time, a list
  needing more than a hundred pages being a server that never ends one.
- **HTTP names the request in its headers.** `Mcp-Method`, `Mcp-Name`, and a
  `Mcp-Param-*` for each argument a tool's schema marks `x-mcp-header`. A tool
  whose marks break the rules (not reached through `properties` alone, not a
  string, integer or boolean, a name that is not a token or repeats ignoring
  case) is left out rather than called wrongly: `McpInvalidTool`.

## The 2025 session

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

## Negotiation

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

## Remembering a version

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
