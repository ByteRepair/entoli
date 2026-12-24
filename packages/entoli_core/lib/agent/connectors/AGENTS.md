# Connectors

A connector is what the user switches on for the agent to reach beyond the
app's own tools: an integration of the device, or an MCP server. `Connector`
(`connector.dart`) is what the two share, and nothing else:

- a `ConnectorKind`: the id an agent's `tools:` list grants it by, its label,
  and the skill whose loading shows the model its tools;
- a `ConnectorAccess`, asked for with `requestAccess`: the system's prompt
  for an integration, the sign-in for a server;
- whether a turn's capabilities offer it (`offeredUnder`), and the tool group
  the agent editor lists it under;
- `prepare`, which readies its tools as their skill is loaded. A
  `ConnectorScope` calls it for each connector behind its skill, from the
  `skill` tool and again at the head of a turn that finds the scope open; an
  integration has nothing to ready, an MCP server connects.

A connector's tool is a `ConnectorTool`, granted by the connector's id, and
most are a `ConnectorCallTool<R>`: arguments parsed into an `R`, the work
done, its `ToolAnswer` marked untrusted unless the connector is `trusted`, and
a call that `changes` something taken through the gate with what
`judgedBeside` adds for the classifier, all of it named untrusted.

The turn's connectors are `ToolOffer.connectors`, typed `ToolSource`:
`Connector` builds tools over a `ToolOffer`, so naming it there would make the
two files import each other, and `connectorTools` turns them back. The scopes
are per turn (`toolScopesOf`): every build's own and each integration's skill,
then one for each connector whose skill none of those names, an MCP server's.
What is each kind's own is in its notes: `../integrations/AGENTS.md` and
`../mcp/AGENTS.md`.
