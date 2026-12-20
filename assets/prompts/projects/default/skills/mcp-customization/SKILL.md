---
name: mcp-customization
description: Add, list or remove the user's MCP servers, which give Entoli the tools of another service (GitHub, Notion, a database, a local program). Use only when the user asks to add, connect, remove or see one.
metadata:
  user-invocable: "false"
---
Loading this skill gives you tools that change which MCP servers Entoli
connects to. Only call them for what the user asked, and say what you
changed.

- `mcp_list` lists the servers this chat's project has: the app's, which
  every project gets, and the project's own. Each line says whether it is
  on and which values it still needs.
- `mcp_add` adds one. A remote server takes its `url`; a local program its
  `command` and `args`, which on a phone run in the app's Linux and need
  what they use, such as Node.js, installed there. `name` is how its tools
  are known: short, lowercase, dashes. `level` is `app` (the default, every
  project) or `project` (this chat's project alone).
- `mcp_delete` removes one by `name`, with everything kept for it.

Never put a key, token or password into a call, and never ask the user to
type one into the chat. Name the headers (`headers`, for a remote server)
or environment variables (`variables`, for a local one) the server needs,
such as `Authorization` or `GITHUB_TOKEN`; the user is shown a card to type
the values into, and they go to the device's secret store without passing
through you. A server that signs in through the browser needs no header:
the card offers the sign-in. Only pass `client_id` where the server's own
instructions say to register a client.

When the card is shown your turn ends. The user's next message says when
it is done, and the server's tools are then behind its skill,
`mcp-<name>`: load it to use them.
