# Errors, and how long the UI waits, in detail

The detail behind "Errors, and how long the UI waits" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — who names an error,
`ErrorEvent` and `RetryEvent`, and what a request is given in attempts. Read it
when changing error reporting or retries.

**An error names where it came from**: "Error: <name> <id>: <what it said>"
for a provider, the name the user gave it and its id. A bare message (a CLI
program's own words, an HTTP body) does not say which of several providers
said it, and that is what tracing it starts from. Whoever owns the source
names it, once, at the point its errors leave it:

- **A provider**, in `LlmProvider` (`providers/provider.dart`): `named` turns
  an error into its own, `naming` wraps a client so every failure is, and
  `namingFailure` does it for one call. Every model it `serve`s (a chat
  model is always its `chatModel`) and every client `_resolveModel` hands
  out goes through these, so each provider
  class, Codex CLI's included, names its errors by being a provider. An
  `LlmException` keeps its type and retryability and gains `provider`;
  anything else becomes a `ProviderFailure` and stays the bug it was. A
  client never adds the name itself, and a message Entoli writes inside one
  does not repeat it.
- **What a client's user raises about a reply** (the agent's stall and
  refusal, `OneCompletion`'s timeout) goes through `client.named`, which a
  client that `NamesFailures` answers and a wrapper (`GatedLlmClient`)
  passes on to the client it wraps.
- **A connector** says its `errorSource`, which `ConnectorCallTool` puts
  before every failure: its kind's label, an MCP server its name, an
  integration over an account the account too.
- **A paired device**: `SharedWorkspaces` names the device on every
  `RemoteWorkspaceFailure` its calls raise.

Live voice sessions (`listen`, `converse`) report their failures as events
from inside the client, and are not named yet.

Failures are reported as they happen: a rejected key or a bad request reaches
`ErrorEvent` on the first attempt, and a retryable one (429, 5xx, a connection
that never opened) emits `RetryEvent` the instant it fails. `ErrorEvent` carries
whether the failure was retryable — read off the exception the query died on —
and that flag is what the controller's automatic retry rounds ask before
re-entering `resume` (see `packages/entoli_core/lib/model/room/AGENTS.md`,
"Automatic retry rounds"); `_fail`, for a failure the turn never reached a model
through, leaves it false. A request that died mid-stream is retryable too, and
safe to resume, because resuming appends to the same reply rather than starting
another.

**The parent agent spends one attempt per request**, `maxAttempts: 1`: the
controller owns the patience, and the two retrying would be the same patience
twice. Sub-agents keep the four-attempt default, a failed worker being a tool
result the parent can redo rather than a turn to give up on. Four attempts with
1s/2s/4s backoff remains what a sub-agent's request gets before it reports
failure upward. A 429 takes a different path: a `RateLimitGate` shared across
the parent and every sub-agent coordinates backoff so a fan-out pauses as one
rather than each-retry-into the same limit (see "Reaching a provider" in
`packages/entoli_core/lib/agent/llm/AGENTS.md`). 429
retries continue for `BuiltinOptions.rateLimitRetryBudget` (5 min default) with
exponential backoff capped at 60s, and never spend the parent's single attempt —
so a rate-limited turn is still governed here, not by the controller's setting.
Where no gate is present (tests against a raw `FakeLlmClient`), 429s fall back
to the per-agent path.

Because nothing is hidden, silence only ever means work, and the UI never
gives up on a turn on its own — the user cancels. A `RetryEvent` is
turn-scoped view state, never a message part, so it is not persisted.
