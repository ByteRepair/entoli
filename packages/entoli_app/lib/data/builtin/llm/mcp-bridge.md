# The tool bridge

The detail behind "A program in the model's place" in
`packages/entoli_app/lib/data/builtin/llm/AGENTS.md` — how Entoli's tools
reach a Claude CLI or an ACP agent over MCP, and the call that waits on
Entoli's loop. Read it when changing `mcp_tool_bridge.dart` or how a session
offers tools.

**Entoli's tools reach it over MCP, and the call is held.** `McpToolBridge`
serves them on an ephemeral loopback port behind a random bearer token,
`tools/call` answered by nothing until the loop has run the tool: the
reply's `tool_use` ends the exchange with the calls (named without the
`mcp__entoli__` prefix), the CLI meanwhile waits on the bridge, and the
next step's tool results answer the held requests — paired to each
`tool_use` by name and input, since the MCP request does not carry the id.
That is how approvals, sub-agents and the rest of the loop stay Entoli's
while the conversation stays in one process with its cache. A call that
arrives before its reply has been read waits as an orphan. A reply the
CLI makes that the loop did not ask for (it ran something itself) marks
the session dead, and the next step starts a fresh one. `MCP_TOOL_TIMEOUT`
is set to a day, a tool being able to wait on the user. Closing is stdin
first, then SIGTERM, then SIGKILL, three seconds apart, with every held
call failed so the CLI is not left waiting on it.
