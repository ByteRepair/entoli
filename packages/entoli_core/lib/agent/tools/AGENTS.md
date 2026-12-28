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

`bash` with `background: true` answers as soon as the command has started
and leaves it running: a server, a watcher, anything that does not exit on
its own. It was added because `&` could not do this: a child backgrounded
inside `toolbox run` inherits `podman exec`'s output, which is the app's
pipe, so the call never came back. A job is a one-shot run, gated and
sandboxed like any call, whose script first points its output at
`.entoli-jobs/<id>.log` in the chat workspace and its input at `/dev/null`
(`backgroundScript`), so nothing it leaves behind holds a pipe of the app's.
The log is named by the call that started the job (`backgroundLog`), not by
the job's number: the number starts again with the app, and a reused one
would write over a log the chat still points at.
The answer gives the job's number, which the `stop` tool takes (the app ends
it: under the sandbox one command cannot signal what another started), and the
log, by the absolute path the shell sees (`shellPath`, as a saved result's), which the model reads
with `tail` or `read`; the number also rides the result as
`ToolResult.jobId`, which is how the chat tells a job's call from a call.

A job starts in the directory the chat's commands stand in
(`Shell.standingIn`), its log opened first so it still lands in the
workspace. It used to start in the workspace, so a `flutter run` after a
`cd` into a checkout found no `pubspec.yaml`.

`BackgroundJobs` holds them per chat on the backend, so a job outlives its
turn. How one ended is a `JobReport` posted to the chat's inbox, with the last
lines of the log (`jobTail`: ten lines, cut from the top to a kilobyte): the
agent hears it as every background report is heard (see "Hearing what was left running" in `packages/entoli_core/lib/agent/subagents.md`), and the room keeps it on the log as a `jobEnded` call event.
It is posted before the job leaves `jobs`, so the chat never sees a job
neither running nor ended. A job the app killed on its way out has no end;
that absence is what "ended with the app" reads. Each is killed after
`timeout`; deleting the chat or quitting the app kills them, and ids are never
reused while the app runs, since the model stops a job by its id.

**A command the chat waits on is a job too.** `ChatJobs.start` is the one path
a foreground and a background command take; `blocking` is the only difference.
A blocking job's output is copied to its log from the run's chunks as it
prints, so moving it to the background leaves the whole of it there. Its end is
the call's own result (its whole output, exit code, violations and wording), no
`JobReport` is posted, and the copy in the log goes. `background()` answers the
call at once with the started answer (`backgrounded: true`, as a sub-agent's
is) and the job then reports as any background one does. The call's own
`timeout` is the job's while it waits; in the background the cap is
`BackgroundJobs.timeout` again. `ShellJob.blocking` says which is which: a
blocking job is drawn in the reply, not as a pill.

Offered where `Shell.canRunInBackground` (the machine's shell, a guest under
proot included), never to a sub-agent: nobody would hear how its job ended. The
chat page draws them as pills and in the reply; see "What is running, on screen"
in `packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.

## Questions

`ask_user` is the one tool that runs nothing: the model puts questions to the
user and the turn waits. Offered with or without a shell — a turn with none
cannot run a command, but it can still ask — which is why the tools are offered
per turn and `unknownTool` is told what was on offer rather than assuming
`bash`.

The call and its answers are an ordinary call/result pair, so `conv.jsonl` keeps
them with no new part type in it, a rewind carries them like anything else, and
the chat draws an answered question back out of what was persisted. `AskUI`
is that: the question on a label, the answers behind the drawer, parsed once and
kept — every visible message is rebuilt on every streamed delta. What it draws
is decided by what parsed, not by the name that got it there: a call named
`ask_user` with nothing askable in it falls back to the generic run label, which
shows the rejection the model was sent.

Every call is reported and every call is answered, which is the invariant that
keeps the next turn from being rejected — but nothing here answers one. A turn
reports its result and the projection words it, so the report is the answer;
`toolRan` is only the ShellResult a command hands back, said as the result of
the call that asked for it. See "One accumulation" in `packages/entoli_core/lib/model/projection.md`.

`packages/entoli_core/lib/model/ask.dart` holds both directions of the format,
`askAnswers` beside `askAnswersFrom`, so the round trip is one file.
`askQuestionsFrom` is deliberately liberal: the arguments are the model's
writing, not ours, so it may batch under `questions` or write one question out
at the top level, and it reaches for whichever word its prompt left in its head
— `angles`, `choices`, `query` for a value. A question with no options is the
one thing rejected, because the panel answers by clicking and there would be
nothing to click. Every question comes back to the model whether or not it was
answered: one that asked three and got two needs to know which one it is still
missing. A skip comes back as agreeing to none of the options: worded as "carry
on with what you have", it had a model pick one itself and rename an event the
user wanted declined.

**Every question also takes a typed answer.** The panel ends each question's
options with a field, and what is typed there is the answer, as text, the
same string slot an option's value travels in — so the result, the label and
a sync peer's `questionsRespond` carry it with no change. The composer is gone
while the panel is up, so without the field a user whose answer is not on
the list could only pick a wrong one or skip. The tool's description tells
the model this, and not to add an "other" option of its own.

`QuestionPanel` takes the composer's place while a request is up — including its
stop button, which is why the panel carries the only way out of it. The rest
mirrors approvals exactly: turn-scoped view state, `_clearQuestions` beside
`_clearApprovals` so an abandoned turn answers its own questions, the completer
created when the event is forwarded rather than when it is awaited.

**Nothing is sent until the user says so.** Picking the last option used to
submit the batch, which made the panel a form with no review: an answer given
two questions ago could only be reached by pressing Back through the ones after
it, and reaching it at all was impossible once the last one was picked, because
picking it was the send. `PromptIndicator` is the fix and the whole of the
navigation — one bar per question, tappable, so any of them is one press away.
Which one you are on and which have been answered are on two channels, height
and colour, so neither is read out of the other.

There is **one button, because there is one action**: send what has been picked.
It reads `Skip` while nothing has been and `Send` after, since those are the two
things the same action amounts to. Two buttons would be two promises, and the
turn cannot be left any other way — `askAnswers` already words an empty set for
the model.

Picking still moves on to the next question, which is the fast path through a
batch; it stops at the last rather than submitting there. Back and Next go dead
at the ends rather than wrapping, the way the thread arrows under a message do
— and asked one question, none of that is drawn at all: `Question 1 of 1` over
a single segment with two arrows that can only be dead is the `1/1` the thread
counter leaves out, for the same reason.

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

The plan is a `PLAN.md` in the chat's own workspace — the directory the model
works in, so the model can read it and edit it around the tools, and the
project workspace stays work another conversation picks up. The file is also
the model's own writing: the tools are line edits over it, never a
re-serialization, and its parser (`PlanDocument` in
`packages/entoli_core/lib/model/plan.dart`) is deliberately liberal — a bare
bullet is a pending task — so a plan the model wrote by hand still reads.

**A task is a title and a plan.** The title is a bullet at the start of a
line; its details are the lines indented under it, a markdown list item's
continuation. That is why a task must start at column 0: a list inside a
task's details is part of the details, not tasks of their own. One-line tasks
were what the user was asked to approve before, and a list of titles said too
little to approve or to work from.

Four tools. `plan_add` records a task (creating the file when there is none),
one call per task, and refuses a call without `details`; `plan_done` ticks
one, by number or by enough of its text to identify it (ambiguous is refused
with the candidates, not guessed), and **takes the next** — marks it in
progress and answers its details — so working through a plan is one call per
task. Go on `present_plan` takes the first the same way, so the work starts
from what the user approved with no call spent asking for it, and yields a
`PlanEvent(activated)` so the room records the plan's start after the reply.
The last `plan_done` yields `PlanEvent(done)`. `plan_next` remains for picking
a plan back up. The trio rides the floor beside the file tools — no shell
needed, so a turn without one has them — and is dropped for a sub-agent through
the `oneShot` flag.

**The plan's lifecycle is the log's** — active, paused, done, cleared — and
`PlanStop.read` is how a stop reads it for the tasks-left note: only an active
plan (or one with no record and a task in progress) carries on. A turn not
handed the plan's tools gets no note, and an active goal takes the stop over
from the plan's: the note is asked only while none is, a chat holding
one tracked work at a time. The user's verbs land mid-turn like `/goal`'s. See
"Plans" in `packages/entoli_core/lib/model/goals.md`.

`present_plan` is the end of planning, and it is the ask tool with a fixed
question: it raises `QuestionRequestEvent` with Go, or changes typed into the
panel's own answer field (see "Questions"), on the
`answer` completer. It publishes nothing. The call carries the plan as a
`PlanCard` snapshot of `PLAN.md` taken before the question is raised (see "The
plan, on screen" in `packages/entoli_core/lib/view/chat/AGENTS.md`), so the
plan is on screen above the panel without a page to open. It used to render the
plan into an artifact, which made a card of every plan whether a page helped or
not; a diagram is now the model's call, made with `artifact`. The panel takes
the composer's place exactly as for
`ask_user`, and a sync mirror renders it the same way — the questions travel
as the request's document (`planApprovalQuestionsJson`), since the call's own
arguments name a title, not a question. The verdict is the tool's result, so
the projection words it with zero changes. The tool is offered where `ask`
is: a headless turn and a sub-agent fold `ask` out of their takes (a Go/Deny
nobody answers would park it on a completer). Nothing answered reads as
"finish the turn", never as "start".

The workflow is the coding skill's ("When to plan", "Plan first"), not the
system prompt's — the prompt carries only the one tool-fragment line, the
skill carries when a plan is wanted at all, what a task's details hold, and
the do-not-execute-before-Go rule. **A plan is for work the user asked to be
done**: a question, research, or a conversation about what the change should
be is answered in prose. The skill used to say "any coding task", and a
"so what's the plan?" asked while still deciding became plan tools and an
approval panel in front of a user who wanted an answer. An unanswered panel
reads "end the turn, the plan is waiting for Go", never "start".

## The task list (the `todo` tool)

`todo` is the plan's light half: a checklist for work of several steps that
nobody needs to approve. Claude Code's `TodoWrite` is the model — the same
`{content, status}` items and wire names, the shape models are trained on.
The plan is for work the user asked to agree to first (see "When to plan" in
the coding skill), and before this a turn too small for one showed nothing
of how far it was.

**Every call is the whole list, and the newest call is the list.** Nothing is
kept beside the conversation: `TodoList.latestIn` reads it back off the log,
so a rewind takes it away with its message, a mirror has it with the reply,
and there is no file for a command to rewrite behind the tool's back. A call
that was refused wrote nothing.

**The list belongs to the chat, not to the turn.** A reply that stops with
tasks left leaves them on screen for the next one, and the newest call anywhere
in the log is the list until a newer call replaces it or an empty one clears it.
Clearing is the model's to do, never a turn boundary's, and the tool's
description is what tells it to: without that a finished list never goes. In an Omada room the strip shows the newest list whoever wrote it.

**The result reads the list back** — what is in progress and what is left —
rather than "ok". That is half of what the tool is for: each call puts what
is left in the newest part of the context, where a long turn's original
request is far behind under command output. One task in progress at a time
is the one rule enforced, the call refused otherwise, since it is what keeps
a step from being passed over unmarked.

**A turn that stops with its own list unfinished is told so once**, through
`beforeStop`, after the plan's tasks-left note. Its own: `Turn.todos` is what
this turn's calls wrote, so a one-line question is not sent back to a job an
earlier reply left. Once, because the loop keeps a budget per tool
(`stopNudges`: the list's one) inside its own, so a stop after the reminder is
taken as meant. The reminder names the ways out — drop a task, clear the list,
or say which are left and why — and the description asks for the same. It is
the model's own report and nothing checks it; the reminder and the open tasks
still on screen are what keep it honest.

**Compaction carries an open list.** Where the newest list is behind the
marker, has nothing written after it and still has tasks open, the summary
message ends with it as `TodoList.carried` words it (`_carriedTodos` in the
projection, through the summary's generic `carried` text), since the
summarizer's prose would only paraphrase it. Only the viewer's own replies'
lists, as a peer's tool calls are never projected.

**A later turn is reminded of an open list, off the log.** `TodoReminder`
(`model/todo_reminder.dart`) is both what a stop is told and this. Where a
fresh turn finds the viewer's list unfinished and `TodoReminder.gap` messages
since it was written or last reminded of, the turn opens with the list as a
system-role `<system-notification>`, logged ahead of the prompt. Nothing is
counted beside the log, the last reminder on it being the mark. A prompt
already on the log (a queued say, a mention list's later member), a
regenerated branch and a command that runs no model get none.

Under an approved plan the description points at `plan_done` instead, so the
two never track the same work. Offered where the plan is: not to a
sub-agent.
