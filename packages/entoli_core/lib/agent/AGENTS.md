# The agent loop

Upstream lineage, the protocol, `LlmStop`, goals and the `!` bypass in full:
`packages/entoli_core/lib/agent/loop.md` — read it when changing the loop, how
a reply ends or how a turn is stopped.

`BuiltinAgent` is mini-swe-agent's control flow in Dart: render the system and
task prompts, ask the model, run the tool calls it made, show it the results,
repeat. Still upstream's: that skeleton (`DefaultAgent.run`/`step`/`query`/
`execute_actions`), the one `bash` tool and its schema, the observation JSON
`observation()` writes (the 5,000-character head and tail now only the
fallback for a result nothing saved, past 50,000 characters rather than
upstream's 10,000; see "Tools" in
`packages/entoli_core/lib/agent/tools/AGENTS.md`), the shell contract `LocalShell` keeps (see
`packages/entoli_shell/lib/AGENTS.md`), and the prompt furniture: the `cd`
prefix rule, the `<system_information>` block, the `cat <<'EOF'` and `sed -i`
examples.

Everything else has diverged, the protocol among it: it exits when the model
replies with no tool calls — the reply text is the answer — or at the step
limit. That is the native API contract (text-only message = finished answer,
tool calls = continue); upstream's `COMPLETE_TASK_AND_SUBMIT_FINAL_OUTPUT`
marker failed on the small models this app targets.

Work known to be unfinished is the exception, by a tool or the provider.
Before a no-tool-call reply ends the turn the loop asks the tools it offered
(`AgentTool.beforeStop`) and, failing them, reads the reply's `LlmStop`; the
first answer goes in as a `<system-notification>` steer and the turn carries
on — at most `maxStopNudges` (two) times a turn, never on the last step. The
tools' is the plan's today: where `PLAN.md` has a task in progress
(`planUnderWay`) a stop is mid-task, and `plan_done` says what is left (see
"The plan" in `packages/entoli_core/lib/agent/tools/AGENTS.md`).

Past those, a goal. Where the chat has an active one (see "Goals" in
`packages/entoli_core/lib/model/goals.md`), the stop goes to `GoalReviewer`:
one call, no tools, a text digest of the last 40,000 characters of the
conversation. The model is the classifier model where one is set, as Claude
Code's reviewer is a small fast model, else the turn's own. Short of the goal,
the reason and next step go in as a `<system-notification>` steer and the turn
carries on; met or blocked goes out as a `GoalEvent` — the room logs it, the
turn never writes the goal — and the turn ends.

How a reply ended is `LlmStop`, one vocabulary each client maps its wire word
into (`stopOf` on `OpenAiClient`, `AnthropicEventReader`,
`ChannelGeneration`); an unknown word is logged and read as an answer. Two
endings are not answers: `truncated` and `refused` run none of the reply's
calls and end the turn in `TurnEnd.error`, which the chat offers to Continue
from the text that did arrive; neither is retryable. A cut-off under the
user's cap names the cap and where to raise it (see "How long a reply may be"
in `packages/entoli_core/lib/agent/llm/AGENTS.md`).

The prompts live in `templates.dart`, adapted from upstream's `mini.yaml` for
a conversation: upstream runs one task and exits, this is asked something else
once the turn is over. `templates.dart` is text, below the tools that use it;
the system prompt's assembly, listing a turn's tools, is `system_prompt.dart`,
above the registry. A turn's prose streams into the bubble as `TextDelta`, its
commands become tool labels, and a no-tool-call reply ends the turn.

## Approvals

Measurements, the classifier's prompt, the sandbox's grants, exits and denials
in full: `packages/entoli_core/lib/agent/approvals.md` — read it when changing
the gate, the classifier or the sandbox.

`approveMode` (`meta.json` over `settings.json`) is read from the policy at
each gated call (see "The policy is read, not held"), so a mode changed
mid-turn decides the next call; a turn's own mode, passed to `BuiltinAgent`,
wins. A sub-agent runs under the chat's mode, its banner in the chat naming
it. Modes: `ask` (every command waits), `auto` (a sandboxed command runs; a
classifier decides allow/ask/deny on the rest), `never`. `approveCommands`
migrates `true` → `ask`, `false` → `never`.

**What the sandbox holds is not judged.** In `auto` a confined command runs
with no classifier and no banner (`PermissionSource.sandbox`): the system
keeps its writes to the grant, its network to localhost, its signals to its
own processes. Judged is the exit asked for (`SandboxExit`,
`packages/entoli_core/lib/model/sandbox_exit.dart`): `bash`'s `network`,
writes still confined, and `unsandboxed`, no sandbox at all. Accepted: a
command can destroy what is inside the grant with nobody asked.

Before the mode, the **rules** decide: `PermissionRule`
(`packages/entoli_core/lib/model/permission.dart`) names a tool, a pattern and a
decision, and the tiers merge chat over project over app (`meta.json`'s
`permissions`, `project.json`'s, the default project's); deny outranks ask
outranks allow whatever tier wrote it.

**A command is matched by its words, not its text.** The parse splits it at
top-level operators into segments, each matched as `plainCommand`'s words
joined (redirects left out): `podman ps 2>&1 | head` is `podman ps` and
`head`, so no pattern knows shell syntax — `*` any text, a trailing ` *`
covering the bare command too, braces for alternatives (`{podman,toolbox} *`).
Every segment must find an allow; a segment whose words are not plain text (an
expansion, a substitution) is matched by no rule.

**A deny or an ask rule holds where the parse cannot read.** Under a sandbox
nothing after the rules would judge the command, so `rulesMayMatch` asks
whether one could match any command in it (`commandHeads`: inside a loop or
substitution too), reading an expansion as anything: with a deny on `rm *`,
`do rm $f` is refused and `do head $f` is not.

**The policy is read, not held.** A turn's `PolicyReader`
(`TurnSettings.policy`) is called at every gated call: a rule saved mid-turn,
or written by a banner's "always", covers the next call with nothing pushed.
It is cheap, the project files being held in memory, and the agent resolves
`~` in a rule's writes, a file tool's pattern and the `writableDirs` with its
own file-tool resolver, so a rule is in the words of the path it meets, guest
or host. A sub-agent gets the same reader.

A rule answers two questions separately: `decision` is whether a match is
asked about; `unconfined` and `writes` what a matching `bash` run may touch —
no Landlock at all, or extra directories beside the turn's grant. `decision`
is optional, so "ask, but run podman unconfined" is one rule. The sandbox half
applies to the commands the rule matches and no others (`rulesSandbox`): a run
is unconfined where every segment that could write matches an unconfined rule,
and `writes` are the union of the matched rules'. The turn's grant is the
chat's workspace, its tmp, the project's workspace beside it, and the tiers'
`writableDirs`.

**Standing `SandboxGrant`s**
(`packages/entoli_core/lib/model/sandbox_grant.dart`): `sandboxTemps`,
`sandboxCaches`, `sandboxToolchains`, `sandboxGit` in `project.json`, on
unless switched off, drawn as toggles on Terminal > Permissions. `_sandboxFor`
adds the ones the policy carries (`StandingPermissions.grants`) to
`extraWrites` (`packages/entoli_shell/lib/sandbox_grants.dart` finds the
folders). `systemTemps` is macOS `/private/tmp` and `getconf
DARWIN_USER_TEMP_DIR`, Linux `/tmp` and `/var/tmp`, nowhere else; `TMPDIR`
still names `.entoli-tmp`, and the grant is for programs ignoring it (macOS's
`mktemp`, bash 3.2's here documents).

Other `SandboxGrant`s: the toolchain caches under the user's home (`~/.cache`,
`~/Library/Caches`, `~/.pub-cache`, `~/.npm`, `~/.gradle`, Cargo's, Go's, the
Flutter SDK's `bin/cache`), the toolchains' stores (`findToolchainHomes`), and
a repository's `.git` (`repositoryGitDirs`, hooks and config included).
Nothing on `PATH` is granted; a setuid program such as `/bin/ps` cannot be
exec'd under Seatbelt at all.

**The rules are policy; the terminal environment enforces them or says it does
not.** Two host drivers can (their `sandboxHelper`): Landlock
(`packages/entoli_shell/lib/landlock.dart`) and Seatbelt
(`packages/entoli_shell/lib/seatbelt.dart`); a phone's app sandbox is the
OS's.

The sandbox itself is a setting, `sandbox` in `project.json` and in a chat's
`meta.json`: the default project's is the app's answer, a project's own overrides
it, a chat's own overrides that, unset is on. Off, the gate's sandbox is null for
the whole turn and its sub-agents, and `auto` judges every command the parse cannot
prove reads only, as it does on Windows.

**Leaving the sandbox is something the model asks for.** Where the environment
enforces one, `bash` carries an argument per exit (`BashTool.exits`; a
sub-agent's is `network` alone). `network` is judged as the command it is — an
allow rule, a `webfetch` rule for a plain fetch, `never`, a banner "Run with
network access?" (`ToolApproval.network`) whose "always" writes the allow rule
— and on Linux a command's localhost is its own. `unsandboxed`'s description
says each way out is for: one folder that keeps taking writes is
`add_directory` once, `unsandboxed` the one-off.

**What the sandbox refused is read off the kernel's own error**
(`packages/entoli_core/lib/model/sandbox_denials.dart`), neither enforcer
reporting it: Seatbelt's EPERM, Landlock's EACCES, read where the confined run
ends in `LocalShell`'s one-shot run and reported on `ShellResult`. The path
must hold a slash, lie outside `CommandSandbox.writes` and `/dev`; at most
five `violations`, worded "Denied by the sandbox" and drawn under "Sandbox".

**A `bash` result steers toward the grant** (`tools/grant_nudge.dart`) on a
sandbox refusal or a second `unsandboxed` request for one folder, widened to
the enclosing repository (`repositoryRootOf`). It rides `ToolResult.notes`,
names each folder once a turn, and is left off where `add_directory` is not
the turn's to call (`grantsDirectories`: `AgentTool.handed`) or `refuseFolder`
(`packages/entoli_core/lib/model/work_folders.dart`) would refuse it.

The two "always" banner answers write the derived rule (`ruleFromApproval`:
the command's leading words, the file's directory, the fetch's host),
persisted to the named tier before the answer reaches the turn.

The directory grant is `add_directory`
(`packages/entoli_core/lib/agent/tools/directory_tools.dart`): the model's ask
for write access outside the workspaces, its banner the whole grant; an always
answer lands the directory in the tier's `writableDirs` instead of a rule.
`writable_directories` and `outsideWorkspaces` list the same set, and the
classifier gets it as `alsoWritable`. `refuseFolder` refuses the root, the
home or a folder holding it, a folder holding the workspaces, and anything
either side of the app's data directory. It rides `ask` and runs top-level
only.

**A project's work folders are the same list, granted up front**: the project
tier's `writableDirs` (its settings page's "Work folders"), merged once by the
repository, counted as inside the sandbox and as `alsoWritable` from the first
call. `grantsNow` drops what `refuseFolder` refuses, each path checked once
per turn. `turnPrompt`'s `workFolders` names them under "## Work folders",
only where the gate `confines` the turn's commands.

In `auto` mode a `PermissionClassifier` (the `LlmClassifier` impl, or
`NoClassifier` with no classifier model configured) is asked before each
`webfetch` call and each `bash` call that asks for an exit or has no sandbox,
its model read with the mode from the policy at every call. `allow` runs
silently, `deny` refuses saying not to retry it, `ask` escalates to the
banner, `sandbox` (`ClassifierVerdict.sandbox`) tells the agent to run the
call again without the exit — the verdict alone, a deny staying a deny. It is
told the exit, the sandbox's write set as "Also writable", and each earlier
call's `violations`. **The rubric allows unless the call is on its ask list**:
what leaves the machine, what loses work the agent did not make, a write past
the workspace, an install onto the machine, `sudo`, stopping someone else's
process. Deny is for irreversible destruction.

**An ask is about its own call.** Nothing counts them. A classifier call that
times out, fails or answers with no verdict is logged and tried once more before
it becomes an ask. `NoClassifier` always asks, which is why the default mode is
`ask` and `auto` is disabled in the settings UI until a classifier model is picked;
`never` is labeled "(dangerous)" in the dropdown.

**The classifier judges a call against what was asked.** Every classifier call
carries a `ClassifierRequest`: what was `Asked` — the message the turn opened
on as the user typed it, earlier messages and steers, the reply that message
answers, what was steered in while it ran, and the user's answers
(`UserAnswer`, off the result's `decidedBy`) — with the chat's active `/goal`,
the plan's task in progress (`planInProgress` over `readPlan`), and the calls
made since the last compaction, their arguments and `violations`, never their
output; the agent's prose is left out so it cannot argue the classifier into a
call. Only the one answered reply goes, the last before the user's message,
which they read and answered.

`Asked` is read off the log (`Asked.fromLog`), not the dressed session; the
calls are the session's plus the running step's up to the call judged
(`ApprovalGate.request`). A sub-agent's request has no plan, and none is read
where no classifier is set.

The prompt puts it first, after the system prompt, the most stable parts
first: earlier messages, the answered reply and the turn's message, then
steered text, goal, task, answers, calls. `LlmClassifier.budgetFor` caps it at
a quarter of the classifier model's window, with a ten-second timeout; calls
keep a fixed share so the head stays a cacheable prefix. It is message
content, so no log line carries it.

The `ApprovalRequestEvent` is emitted *before* the agent waits on it, because the
banner is where the answer comes from: the completer is created when the event is
forwarded, not when it is awaited, and an answer completes it in place rather than
removing it. A turn that ends with one outstanding denies it.

`ApprovalBanner` carries Deny, Allow, **Allow in Chat** and **Allow in
Project**, the last two writing the derived rule and offered only where rules
are writable (not a mirrored chat). It shows the call, not the tool:
`ToolApproval.argumentsText`, set by the caller a line above the gate call for
`bash`, `webfetch` and `add_directory`, the raw JSON the fallback. Several
waiting are one banner at a time (`ApprovalPrompts`), paged with `PromptPager`
(`prompt_pager.dart`).

**The deterministic tiers answer before any mode does.** An uncovered `bash`
command is consulted per segment and every segment must find a cover: one the
parse proves **non-modifying** (`safe_command.dart`), or a fetch the network
rules cover (`webfetch` and `curl`/`wget` share one decision and one `webfetch *` rule). What is uncovered asks, in every mode — a git commit outside the
workspaces included, which a rule answers for where it recurs.

## Running a command yourself

The `!` bypass and stopping a turn in full:
`packages/entoli_core/lib/agent/loop.md`.

A message starting with `!` is a command: `BuiltinBackend._runBypass` runs it
and ends the turn — no model call, no tools, no approval — the check coming
before the model is resolved, which is what makes `!ls` work with no provider
configured. It runs in the chat's persistent shell, in the same workspace and
under the same `commandTimeout`; `_RunningTurns` holds a stop callback, so a
command's `kill` and an agent's `cancel` are the same thing.

`shellBypassCommand` in `packages/entoli_core/lib/model/shell.dart` is the
whole of the syntax, read by five places: this, the composer, the bubble,
`suggestTitle` and `endsUnfinished`. A bare `!` is a command too — an empty
one.

The turn writes one `ShellRunPart`, holding command and outcome together:
deliberately not a `ToolCallPart` and its result, since nothing called a tool
and a model reading the conversation back would find itself having chosen
something it never did. The projection words it as an assistant message —
`shellRunTranscript`, `observation` with a sentence over it saying who ran it;
as the user it would be two user messages in a row, which not every provider
accepts. The live session is filled through `projectionOf`, the reply carrying
no id; everything the projection reads — the date, an attachment's bytes, what
a `/skill` stood for — is on the prompt. See "The projection".

**Stopping a turn waits for it to end.** `abort` kills, then waits for each
turn to forward the killed command's result — the `!` turn's `ShellRunPart`,
the agent's tool result — and wind down, with no timeout: a turn given up on
after a grace kept running and wrote under the next turn's session. So every
wait in a turn answers the stop. The stop is a signal the turn registers
before it does anything, so the agent, the command and the sub-agents revived
ahead of the agent all hear one sent before they existed. A model call and a
retry's wait are dropped rather than waited on. A turn being stopped has its
own `DoneEvent` swallowed, so it ends once, and aborted.

**Two things outside this file ask the same question**: `endsUnfinished` never
offers a `!` turn to be carried on (see "Carrying on an interrupted turn" in
`packages/entoli_core/lib/model/resuming.md`), and `ChatRepository.suggestTitle`
names nothing from one.

## Hearing what was left running

Background reports, their inbox and the wake limits in full:
`packages/entoli_core/lib/agent/subagents.md` — read it when changing how a
report is kept or wakes a turn.

A job, a sub-agent sent off with `background: true` and a sub-session all finish
after the call that started them was answered. Each finish is a `BackgroundReport`
(`model/background_report.dart`), posted to the chat's `ChatInbox`, which the
backend holds per chat; the inbox is the one record of what the agent has not heard.

A report is heard one of two ways, and only once. While a turn runs, the next
tool result carries every unheard report's `note` (`ToolResult.notes`, beside
the output rather than in it). Between turns the room wakes the agent: on a
report with no turn running it starts a turn whose prompt is the report's
`notification`, a `<system-notification>`, and marks it told; a report landing
while the last reply is being written wakes it the same way once the room is
quiet. A turn stopped or failed wakes nothing. The room does the same right
after it loads, which is how a sub-session's report reaches a parent nobody
had open.

**What was stopped wakes nobody**: a job stopped, a sub-agent stopped, a
sub-session whose turn was aborted — the `notification` is null, and the agent
hears of a user's stop only as a note on its next tool result. Reports start
at most `Background.maxWakesInARow` (25) turns before the user says something,
counted off the log (`MessageSender.app` on each wake's prompt); past it a
report waits for the next step of the turn the user starts. The chat draws the
wake's prompt as the app's note; see "When a turn is over" in
`packages/entoli_core/lib/model/room/AGENTS.md`. The agent has no tool to wait
with.

## Sub-agents (the `task` and `send_message` tools)

Delegation, the background, transcripts and sub-sessions in full:
`packages/entoli_core/lib/agent/subagents.md` — read it when changing a
sub-agent or `Delegation`.

**A `task` call has the answering participant schedule delegated turns** (see
"The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`): each sub-agent is a
participant — its own `BuiltinSession`, its own transcript, revived through
`projectionOf` — sub only in the reply route, its events never reaching the
controller that writes `conv.jsonl`, so it cannot address the room. Omada
changes that one thing: the named member addresses the room directly and
`task` goes away, the contract replacing its prompting being My Team's note
(`assets/prompts/projects/my-team/system/instructions.md`).

**A sub-agent is a conversation, run by the same room as a chat.** A turn is
addressed by a `ConversationRef` (`model/conversation_ref.dart`): a chat, or
one of its sub-agents by id. The backend keys its sessions, controllers and
running turns by it, and `SubAgentRooms` (`model/room/sub_agent_rooms.dart`)
holds a `ChatRoom` for each sub-agent, its host answering as the sub-agent's
agent alone and unwatched. So a sub-agent's turn is queued, steered, stopped,
recorded and carried on by exactly the code a chat's is.

**Where a turn sits is the one difference.** `TurnSeat` (`turn_seat.dart`) is
sealed: a `ChatSeat` has the user beside it, a `SubAgentSeat` does not, so it
has no `ask_user` and no `start_session`, and runs over one-shot commands,
with no memory, instruction files, goal, profile, triggers or background jobs.
It shares the parent's model, shell, workspace and approve mode: a command it
asks about is a banner in the chat, naming it (`ToolApproval.asker`), which
`ChatSubAgents.approvals` carries up from every depth.

**Sub-agents nest**, as deep as Settings > LLMs > Sub-Agent Spawn Max Depth
(`subAgentMaxDepth`, 3 by default, Claude Code's
`CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`): a chat's own are depth 1, and one at
the limit, or whose agent has a `tools:` list, has no `task`. A transcript
stays `subagents/<id>.jsonl` whatever the depth, so a conversation reaches
only the ids it started. **Only a chat's sub-agents run in the background**;
below the chat `background` is not offered.

A sub-agent's id is the id of the `task` call that started it, and the result
says it. `send_message` to that id says something to it, as a user message
addressed to its agent (`ChatRoom.ask`); an idle one answers over its own
transcript, and its answer is the call's result. One still working is steered:
the message is read at its next step, the call answered at once, and what it
says back reaches the parent as a `SubAgentReport`. A sub-agent whose room is
gone is found again by its transcript.

Its answer is the call's result only where its turn finished: one stopped, out
of steps, interrupted or failed is a failed result that says so, with what it
had said by then (`Answer.resultFor`). A sub-agent compacts between turns
through the same `ChatRoom.compactIfFull` a chat's controller calls
(`ChatRepository.fillsContext`).

Two options on `task`, separate questions:

- **`fork`**: fresh or forked is what the sub-agent starts from. Fresh, the
  prompt is its whole task. Forked, its transcript opens on the parent's
  conversation up to the message that started this turn (`forkOf`), the reply
  under way left out, the parent's replies labelled as the parent's, and the last
  compaction whose boundary it copies included (`forkRecords`).
- **`background`**: whether the call waits. In the background the call answers at
  once with the sub-agent's id, the sub-agent works on past the turn, and its
  answer is a `SubAgentReport`. A chat runs at most `SubAgentRooms.maxInBackground`
  at once (a `FifoLimit` per chat, the one `RateLimitGate` takes turns in too); a
  wait is per call, a sub-agent's background asks running one after another
  (`_SubAgent.inTurn`). One waiting is listed and stoppable; stopped, it never
  runs, reports that it was stopped, and its log says so (`ChatRoom.withdraw`).
  One the app's going left unfinished is carried on as its room opens
  (`ChatSubAgents.carryOnBackground`); a call the conversation still owes an
  answer is left to the turn carrying it on (`Delegation.resume`). An interrupt
  stops its turn under `ChatSubAgents.interrupting`, so its cancel interrupts the
  sub-agents it waits on rather than stopping them.

The tools reach the rooms through `Delegation` (`model/delegation.dart`), the
port a turn holds, bound by a `DelegationFactory` that `main` hands the
backend. The ones at work are each conversation's `ChatSubAgents`, which
outlive the turn; `RunningStrip` draws them as pills, `stop` ends one, and a
turn's stop stops the ones it waits on. `DelegationTool`
(`tools/delegation_tools.dart`) is what `task`, `send_message` and
`start_session` share: batches run concurrently, capped by
`BuiltinOptions.maxConcurrentSubAgents` (8 by default; deep-research can fan
out to 75), results answered in the calls' order.

Non-delegation calls in the same message run first, in order. An answer is
read off the recorded message when the run ends, so one carried on after an
interruption answers with both halves. See "One accumulation".

### Their own transcripts

A sub-agent writes one, at `<chat>/subagents/<id>.jsonl`, a `ChatRecord` log exactly
like `conv.jsonl`: `replay` reads it, `projectionOf` puts it back in front of a model,
and a missing `turnEnd` means what it means anywhere else.

Each exchange is two messages: what it was asked (a user message addressed to
the `@agent`) and its answer, named after the call it answers — the `task`
call or a `send_message` one — so the parent's log and the transcript pair up
by call id (`exchangeIn`), and the projection is the sub-agent's own
(`viewer`). A fork's transcript opens with the copied conversation.
`ChatRepository.appendTo(ref, ...)` writes it; there is no `state.json` for a
sub-agent.

### Following one while it runs

The `task` drawer draws the transcript from the records the log writes:
`appendTo` appends into the repository's `SubAgentFeed`, announcing each
append numbered by where it starts as `subAgentAppends` (the drawer and the
sync hub both listen); a run whose log has closed is read off the file
(`ChatStore.readSubAgentRecords`).

**The number is the whole of the consistency**: a reader snapshots and
subscribes at two moments, so an append can repeat or go missing;
`growTranscript` skips the first and calls the second a gap. The cadence is
the recorder's checkpoint, a second: the drawer follows the log, not the
tokens.

### Carrying one on

`BuiltinBackend._reviveSubAgents` runs before the resumed session is built. A `task`
or `send_message` call in the interrupted reply whose result never landed is answered
by `Delegation.resume`: the sub-agent's room carries its own cut-off reply on
(`ChatRoom.resume`), the user's Continue one level down, so there is one mechanism
and not two. Only where the transcript's last message is that call's answer.

**Nothing asks, and nobody is told**: a sub-agent is machinery inside a turn
the user has already said to continue, so reviving one needs no button, tool
argument or prompt. A fan-out of 75 that lost five keeps the seventy that
finished.

The revived results go out as ordinary `ToolResultEvent`s before the agent's
own, folded into the history first so the session is projected from a
conversation that already has them; what background work reported meanwhile
rides the last of them as notes. A call with no transcript is left alone: the
projection's "this was interrupted" is the honest answer.

## Sub-sessions (the `start_session` tool)

Sub-sessions and their reports in full:
`packages/entoli_core/lib/agent/subagents.md`.

## Untrusted text

A web page, a search's results, what the browser shows and what an integration
reads can be written by anyone, and so can carry a prompt injection. Such a
result has `ToolResult.untrusted` set, a fact like the rest of it, and the
projection words its output between `<untrusted-text>` tags, which the system
prompt (`untrusted-text.md`) says to take no instructions from. The same tag
inside the text is defused (`untrustedText`), or a page could close it and go on
as the app. So what the app itself has to say of a result goes in its `notes`,
outside the tags: the browser hint, what the user did in the browser, a
human-verification check. Not marked: what a command prints, `curl` included,
and a file once it is in the workspace.

## Compaction (the `compact` callback)

Pieces, usage and the Total Context ceiling in full:
`packages/entoli_core/lib/agent/compaction.md` — read it when changing
compaction.

`AgentBackend.compact` is the summarizer: the conversation projected as any
turn would read it, one user message over it (`compact_prompt.dart`, the merge
rules riding in it), one reply cut by `summaryFrom`. It runs on the chat's own
model and guards on `_running.any`; null with a `logFailure` line like every
background call.

**Too big for one ask is read in pieces, in order**: `SummaryPieces` (in
`compact_prompt.dart`) cuts the messages after the newest marker into pieces
that fit the window with room for the summary (half the model's window), each
asked opening with the summary so far — the first with the marker's own — so
the marker ends at the newest. A piece is whole steps (a user turn, or a
response with its tool results); a step too big for an ask keeps the start and
end of its longest texts with `CompactPrompt.cutNote` where the middle was. A
piece that errors or answers empty is asked once more.

**A compaction that lands nothing says why, on screen and in the log.**
`compact` answers a `CompactOutcome`: `Compacted` with the marker, or
`NotCompacted` with a sentence for the user. The manual turn ends as `error`
with "The conversation could not be compacted." and the reason on its reply;
an automatic one has no turn, so the reason is `ChatViewState.compactFailure`,
drawn as a red divider where the marker would have been (see "A compact turn,
and its divider" in `packages/entoli_core/lib/view/chat/AGENTS.md`).

**Usage is parsed, not estimated, where the provider says anything**:
`LlmUsage` rides `LlmCompletion` (Anthropic's usage objects, OpenAI's
final-chunk `usage`, asked for with `stream_options.include_usage`), reported
through `onUsage` and answered by `usageFor`. `contextWindowProvider` resolves
the chat's model the way a turn does (`chatModelOf`) and asks
`contextWindowOf` among the endpoints a turn would reach.

**Total Context is a ceiling**: `AppSettings.totalContext` ("Total Context"
under Settings > LLMs, 256k default) caps the window the threshold is a share
of — the model's or it, whichever is smaller — and the context page draws the
same capped window. The summarizer's budget is half the model's real window
where known.

The marker lands through `ChatRepository.appendCompaction` — `_rethread` with
a `CompactionRecord`, reached from the room through `Rewrites.make`, which
marks it in flight. The summarizer's one-shot read is `_oneCompletion`, shared
with `ask` and the memory extraction.

## Attachments (`attachment_save`)

A chat's `resources/` is read-only to the agent (see "Read-only directories"
in `packages/entoli_core/lib/model/AGENTS.md`). The projection's note names each
attachment with its path
— `(attached, read-only: spec.pdf at <path>)` — and that path is the host's in
every shell: proot binds the chat's `resources/` at its own host path, and iSH
mounts it read-only over the data-directory bind it has at its host path
already. Both take it from `Shell.start`'s `readOnly`, which the backend builds
once per turn (`_readOnlyFor`) as the chat's `resources/` plus every prompt
directory its project reads (`promptDirsOf`, over the same tiers as the
library, My Team's included where the project runs Omada), and hands to the
agent, its sub-agents and a `!` command alike, so the guests guard the same
places. One path for every shell keeps the wording the same whichever one a turn
runs under, and needs no prefix of its own.

`read` reads under it without asking, though it is outside the workspaces.
`write` and `edit` refuse it outright rather than gate it, pointing at
`attachment_save`, which copies an attachment to `attachments/<its name>` in
the chat workspace (or `dest`) as a new file the agent can change. A tool and
not `cp` because a copy of a read-only file comes out read-only. A turn locks
its chat's `resources/` as it starts (`ChatStore.lockResources`), for chats
whose files were saved before the lock existed or arrived by restore or sync.

## Artifacts

`chats/<id>/artifacts/<artifact-id>/` holds the files the model published,
copied from its workspace when it called the `artifact` tool, with the base
stylesheet (`packages/entoli_core/lib/model/artifact_style.dart`) injected into
the entry file **at publish time**. That timing is load-bearing: the desktop
opener serves the directory over `file://`, so the entry file on disk must
already be the whole page — `read` and every later reader see the same styled
file, and a temp copy at open time would break every relative reference beside
it. Phones layer their runtime path (the loopback HTTP server under the in-app
web view, `entoli_webview`) over the same copy, where the marker makes a
second injection a no-op. Artifacts published before the injection moved open
unstyled on desktop until re-published.

A mirrored chat's artifact has no local directory: the sync hub carries it as
one zip over the ordinary resource channel (see "Attachments" in
`packages/entoli_app/lib/data/sync/mirroring.md`), `unzipRemoteArtifact` writes it
to a temp directory, and the local paths take it from there. That staging is a
port (`RemoteArtifacts` under `core/platform/`, the hub a one-method
interface), not a page: it owns the temp directories, replacing the previous
one for the same chat and artifact only when the next checks out.
