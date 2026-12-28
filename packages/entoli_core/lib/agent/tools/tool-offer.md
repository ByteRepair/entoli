# The tool offer in detail

The detail behind "Tools" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — the one value a turn's tools
are decided by, the scopes, the prompt's tool names and what an agent's list
picks. Read it when changing which tools a turn is offered or how they are
named.

## Tools

**One value decides what the prompt names and what the tool list carries.**
`ToolOffer` is everything that decides which tools a turn has and how each is
worded: `AgentCapabilities` — the platform's facts (a shell, web search) with
the turn's `disabled` set folded out, then narrowed by the agent to what it
was handed — beside the facts no capability names (a memory store, a model
that sees images, the room). Every tool is built over it and reads its own
gate off it (`offered`). `registry.dart` lists them all, in the order the
model is handed them; `offeredTools` is the ones a turn has, and three things
read it: the request's tool list, the system prompt (each tool's `fragment`
in the sentence about calling a tool, its `section` after, in registry
order), and the dispatch — a call to a tool the turn was not offered is
answered as one that does not exist. The prefill builds the default offer
and reads the same three, so its warmed prefix is the one a turn sends.
What a turn *can run at all* is the platform's fact, which the offer passes
through — `bash` and the prompt around it change with the shell. Sub-agents
read the parent's capabilities through `unattended`, which zeroes `ask` and
keeps `task` only where the sub-agent may nest further (see "Sub-agents" in
`packages/entoli_core/lib/agent/subagents.md`).

**A tool the model rarely needs is hidden in a `ToolScope`** until the session
has loaded the skill that opens it, so the everyday list stays short. A scope is
a class beside its tools: the skill's name and the tools it holds, which is said
there alone, a tool knowing nothing of being in one. `tool_scopes.dart` lists
them, and `offeredTools` adds the tools of the open ones after the everyday
list. Whether one is open is `BuiltinSession.loadedSkills`, read off the
messages, so it holds after a restart: a `skill` call, or a `/name` the
projection stamped on the message (`LlmMessage.skill`). The tools arrive on the
step after.

A call to one still hidden is answered with the skill to load (`notHanded`),
since a compaction can take the skill out of the conversation, and only where
the agent can load it (`SkillTool.reaches`), as for any text that names such a
skill. How to use them is the skill's to say rather than a `fragment` or
`section`, which would reach the model a turn late and change the prompt under a
warm prefix; the skill's text is not resolved for tools, so it names only tools
every turn with the scope has, and the rest say their own part in their
descriptions. Its one block is `{{#signed}}` (and `{{^signed}}`), kept or
dropped per turn by `PromptLibrary.withAttribution` from the turn's
`TurnSettings.madeUsingEntoli` (Settings > Profile's "Made using Entoli"). No
bundled skill uses it: the co-author trailer is in the turn prompt, where a
compaction cannot drop it.
`SkillTool` leaves out a skill whose scope holds nothing this turn may have. The
integrations' scopes come from their kinds (see "Behind a skill" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md`). To add another: the
class, its line in `tool_scopes.dart`, and a `SKILL.md`.

**Prompt text names only tools the turn is handed.** A name the model reads and
cannot call gets guessed around: a description naming `location_get` on a device
without it had the model invent the user's city. So text that names another tool
puts the name inside `{{#tool}}…{{/tool}}` (or `{{^tool}}` for the words without
it), in the markdown prose and in a tool's description and schema alike.
`handedProse` resolves the blocks against what the turn is handed, through the
model's `resolveBlocks`, for the system prompt and for `toolDefinitions`, which
is the only way a tool reaches a request. A fragment several tools share comes
from `sharedFragment`, so it lists only the handed members.
`packages/entoli_app/test/data/builtin/tool_mentions_test.dart` holds this over
the offers that differ, every agent list of one tool and of all but one
included.

**Then the agent picks.** A tool with a `group` is one an agent may be
granted, and the offer's `AgentDefinition` decides it by `id` (see "Tools per
agent" in `packages/entoli_core/lib/model/skills-and-agents.md`); a tool with
none — `ask`, `task`, `send_message`, `start_session`, `stop`, `end_turn`,
`list_participants`, `skill_search`, `integration_enable` — is not an agent's
to be granted, so no list adds or takes it. `task` is the one withheld on its
own: an agent whose file has a `tools:` list starts no sub-agent, since one it
started would run past that list (see "Sub-agents" in
`packages/entoli_core/lib/agent/subagents.md`). A tool that changes something
the user owns is never machinery: `set_profile` and `set_tone` are grantable,
and their own gate (the customization scope) still applies on top. `group` is
also where the agent editor lists it. Two tools may share a name and differ by
`id`, and `offeredTools` keeps the first an agent picked: `bash` and
`bash(readonly)` are one tool to the model.
