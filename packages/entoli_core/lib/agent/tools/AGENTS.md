# The tools

## Tools

**A tool is one class, and everything about it is in it** (`tools/`): its
name, description and schema, whether a turn is offered it, its spinner
label, what it adds to the system prompt, and what it does. `AgentTool` is
the base, every member a getter so a tool answers from a constant or works it
out (`bash`'s description reads whether the turn is one-shot,
`browser_upload`'s schema whether the user picks the files). A tool's file is
named after it, and a group that shares one subject — the browser's, the
plan's, the memory's — shares one file and, where it has one, a base class.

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
keeps `task` only where the sub-agent may nest further (see "Sub-agents" in `packages/entoli_core/lib/agent/subagents.md`).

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
agent" in `packages/entoli_core/lib/model/skills-and-agents.md`); a tool with none —
`ask`, `task`, `end_turn`, `list_participants` — is the turn's machinery, which
no list adds or takes. `task` is the one withheld on its own: an agent whose
file has a `tools:` list starts no sub-agent, since one it started would run
past that list (see "Sub-agents" in `packages/entoli_core/lib/agent/subagents.md`).
A tool that changes something the user owns is never
machinery: `set_profile` and `set_tone` are grantable, and their own gate (the
customization scope) still applies on top. `group` is also where the
agent editor lists it. Two tools may share a name and differ by `id`, and
`offeredTools` keeps the first an agent picked: `bash` and `bash(readonly)` are
one tool to the model.

**`ReadOnlyBashTool` is `bash` for an agent that only looks**, off by default
and `explore`'s. It refuses, as the call's result and ahead of the gate, any
command with a segment `profileSegment` cannot prove non-modifying — a
redirect to a file, an install, a fetch, anything the parse cannot model — and
hands the rest to `bash`, whose gate and rules still apply. It offers no
`unsandboxed`: the sandbox confines writes, so leaving it buys a read nothing
and would only raise a banner. The refusal is the
tool's rather than the mode's because a sub-agent runs under `never`: without
it, nothing but the agent's own prompt stood between `explore` and a write.
A word led by `$ENTOLI_PROJECT_WORKSPACE` or `$ENTOLI_CHAT_WORKSPACE` reads as
a path (`plainCommand`), since the app sets both last to a workspace and a
sub-agent's commands start in the chat's, not the project's: without it, a
read-only agent could not list the project it was sent to.

**What a running tool may reach is `Turn`** (`tools/turn.dart`): the
workspaces and the shell, the gate, the user (`approve`, `answer`), the
collaborators a turn may or may not have been handed — a tool whose
collaborator is missing is not offered, so it reads its own with `!` — and
control (`cancelled`, `untilStopped`, `endTurn`, `perform`). **What a call is
blocked on is a `TurnAction`** (`model/turn_action.dart`): its call id, its
result, and the `CallControls` the user may use while it runs — stop it, or
move it to the background, which answers the call at once and lets the work
run on. One interface for a command and a sub-agent, so the card, the room and
the loop need not know which. `perform` registers the action for the turn,
reports its output as it prints, and lets a stop or a steer read now
(`SteerInbox.preempts` — a change asks the turn to read the box at the step it
is on) end the wait. `BuiltinAgent` is the one implementation: it keeps the
loop, the query and the session, and hands each call to its tool. A tool that
answers `batched` — `task`, today — gets a message's calls to it together
(`runAll`), after the message's other calls, so a fan-out is the tool's
business rather than the loop's.

**The gate is `ApprovalGate`** (`approval_gate.dart`), one per turn, holding
what is the turn's: the policy as the current call reads it and the directories
granted mid-turn. It hands a call's outcome back on a `GateOutcome` the caller
made — the result and what decided it — rather than on state any other call
could read. What a rule is matched against is the caller's to say: a subject (the path for the file tools, the URL for a
fetch) or the parse for a command.

Adding a tool is a class beside its kin and a line in the registry; where the
chat should show it differently, a `ToolUI` too (see "Activities, on screen" in
`packages/entoli_core/lib/transcript/AGENTS.md`). A name the chat draws lives
in `packages/entoli_core/lib/model`, beside what it is about, since the log
records it and the UI reads it.

One thing the prompt has to say explicitly, learned from watching a real model
fail: that a command only runs when the `bash` tool is called (a model shown a
fenced ```` ```echo foo``` ```` will imitate the fence and write the line as
prose, which does nothing). Finishing is native — the model just replies with
text and no tool call — so no marker instruction is needed.

**A result too large to word in full is saved to a file, and the model reads
its start and the path.** Claude Code's own mechanism, copied from what was
measured of it (Claude Code 2.1.321, probed from its own `Bash` and `Read` and
confirmed in its bundled source) rather than from memory of it: a result
longer than its tool's limit is written whole to a file, and in its place the
model reads

```
<persisted-output>
Output too large (49.8KB). Full output saved to: <path>

Preview (first 2KB):
<the first 2,000 characters, cut back to the last line break past 1,000>
...
</persisted-output>
```

word for word (`persistedOutput` in `templates.dart`), sizes in kibibytes to
one decimal. The limits are Claude Code's: `bash` at 30,000 characters
(`BashTool.outputLimit`), every other tool at 50,000, and none for `read`,
which bounds itself, and `ask_user`, whose result is the user's own words — a
tool's `inlineLimit`. It is one place for every tool, as Claude Code persists
in its tool-result layer rather than in each tool: `BuiltinAgent._savingLarge`
wraps each call's events, batched ones included, the way `_withJobNotes` does,
and `saveIfLarge` is the one test of "too large", which the user's `!` command
asks too, with `bash`'s limit. The file is `.entoli-output/<call id>.txt` in
the chat's workspace (`saveOutput`; the id made a file name by `fileStemOf`, as
a job's log is), beside the jobs' logs, so `read` and `tail` reach it from
every shell, a guest's included. The model is given it as an absolute path
(`shellPath`) — the guest's where the commands run in one, which `read` maps
back — so a `tail` after a `cd` still finds it; a job's log is named the same
way. It goes when the chat's workspace does. Not
`.entoli-tmp`, the model's own scratch it is told to fill and may clear: a path
the conversation still names must keep naming something. Never over another
call's file: a provider with no ids of its own numbers them per response, so
`call_0` comes round again and the next save is `call_0-2.txt`.

The path rides the result as a fact, `ToolResult.outputFile`, and the output
stays whole on the log — the chat shows all of it, and a mirror, which reads the
log and never runs the turn (see "Driving a turn from the other end" in
`packages/entoli_app/lib/data/sync/AGENTS.md`), shows all of it too, the path
naming a file on the home device only the home device's turns are ever given.
The projection words the notice from the fact, so a reload words what the live
turn did. A result with no file — a log from before this, or a save that failed
— is worded whole up to 50,000 characters and cut to its ends past that,
upstream's elision kept as the fallback; a `read`'s is always whole. The user's
`!` command saves on `bash`'s terms, onto `ShellRunPart.outputFile`.

What this replaced was the elision alone, at 10,000: a build log's middle was
gone with no way back but running it again, and every result up to the
threshold rode the context whole. The chat that prompted it spent 1.2M
characters on command output and 2.66M on reads.

**`read` pages, on Claude Code's terms.** With no `limit` it returns 2,000
lines from `offset` (`readLineLimit`), and says where the rest starts when the
file goes on — Claude Code leaves that to its description, and a silent cut
read as the whole file. A read is held to 25,000 tokens (`readTokenCap`),
counted the way the app estimates tokens everywhere else, four characters
each. Over it, a read of the whole file — no offset past the first line, no
limit — is the whole lines that fit, closed by Claude Code's `[Truncated:
PARTIAL view — …]` naming the next `offset` and `limit`; one line longer than
the cap is cut by characters. A read that named a range is refused with
Claude Code's own "File content (N tokens) exceeds maximum allowed tokens
(25000)…", the range being the model's to narrow. `readPage` is all of it.

Every tool call gets an answer, including the ones never run — after an abort,
for a tool that does not exist. A provider that sees a
`tool_use` with no matching result rejects the *next* turn, so padding them with
"this command was not executed" is what keeps the session usable.

`BuiltinSession` holds the conversation as the model sees it, per chat, for as
long as the app runs — which is the whole of its lifetime, so `resetSession` and
an empty one at the head of a turn are filled from the log through
`projectionOf`. In a room, a warm session no longer means a caught-up one:
**`BuiltinBackend._syncSession` is the one rule every participant catches up
by.** A dispatch's history is the room's thread ending before the prompt; the
span the log gained since the session's covered ids (`BuiltinSession.covered`,
the ids the conversation words) words onto the covered end — a gained message
at a time, each confirmed against the tail's next slice while the tail holds
out, the rest worded as one span and all the reads it batches — so nothing
words twice and the warm prefix stays a prefix. What the log no longer explains
— a rewind the explicit reset missed, a tail richer than the log (a checkpoint
that failed, an aborted turn's last second) — is re-worded **from the log
itself**: the store's records, replayed, never the caller's history, whose
stale copy is what a held session is there to win over. A held-warm session
with no history and a held one a wordless log cannot resolve against are both
left as they stand; the next dispatch syncs over whatever the log says then.
A rewind, a thread move and a compaction land on `resetSession`, which
drops every session the chat holds — each participant's next dispatch
refills from the full thread it is sent with, the room's catch-up of last
resort. Sessions are kept per chat, one per participant who has spoken
there. A resume
rebuilt its session over the interrupted reply, whose wording the continuation
carried past its covered id: the next confirm says so and fills whole once,
warm again after it. The projection words a message out of its own records
(the cwd note included), so a wording of a span is what a projection of the
whole span also builds, which is what makes the confirm-then-append
parity-honest.

## Background jobs

`background: true`, the job's log, the blocking job and how one ends:
`packages/entoli_core/lib/agent/tools/background-jobs.md` — read it when
changing them.

## Questions

`ask_user`, the typed answer and the panel:
`packages/entoli_core/lib/agent/tools/questions.md` — read it when changing
them.

## Web search (the `websearch` / `webfetch` tools)

Web search, `weather`, the browser fallback and a refused fetch:
`packages/entoli_core/lib/agent/tools/websearch.md` — read it when changing
them.

## The browser (the `browser_*` tools)

The browser's tools, gating, uploads, notes and signing in:
`packages/entoli_core/lib/agent/tools/browser.md` — read it when changing
them.

## Images (the `image_generation` tool)

Images, the layers and PDFs:
`packages/entoli_core/lib/agent/tools/images.md` — read it when changing
how a model is sent them.

## Skills (the `skill` tool)

`skill`, `skill_search`, customization and `create_skill`:
`packages/entoli_core/lib/agent/tools/skills.md` — read it when changing
them.

## The room's roster (the `list_participants` tool)

An omada turn carries the room's roster: `list_participants` answers each
member's handle (sigil on) and their description, from the project's agent
library — the same tier walk the composer's `@` menu serves. The turn's
Omada answer travels as `TurnSettings.omada`; the backend turns it into the
agent's `roomParticipants`, and non-null there is the one gate the tool
list and the dispatch share: a call where the turn holds no room finds
`unknownTool`. Read-only and instant, like `skill` — no approval, no
running label. Athena is always on it.

`end_turn` rides the same gate plus `mayDecline`, which the room sets where
the turn may decline its say: a handoff, or a say that named its answerer —
never one routed by default, nor a resumed turn (see "A say nobody else was
asked cannot be declined" in `packages/entoli_core/lib/model/room/AGENTS.md`).
Its call sets `_ended`, and the loop stops after that batch rather than asking
the model again — the follow-up step would be the reply the call declined to
write. See "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md` for what a silent reply is.

## The plan (PLAN.md)

The `PLAN.md` file, its tools, `present_plan` and the lifecycle:
`packages/entoli_core/lib/agent/tools/plan.md` — read it when changing them.

## The task list (the `todo` tool)

`todo`, the list on the log, the stop nudge and the reminder:
`packages/entoli_core/lib/agent/tools/todo.md` — read it when changing them.
