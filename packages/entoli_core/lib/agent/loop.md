# The agent loop in detail

Upstream lineage, the protocol, `LlmStop` and goals, and the `!` bypass. Read
it when changing the loop, how a reply ends or how a turn is stopped.

`BuiltinAgent` is mini-swe-agent's control flow in Dart: render the system and
task prompts, ask the model, run the tool calls it made, show it the results,
repeat. What is still upstream's, and it is worth knowing which parts are: that
skeleton (`DefaultAgent.run`/`step`/`query`/`execute_actions`), the one `bash`
tool and its schema, the observation JSON `observation()` writes — key for key,
the 5,000-character head and tail included, though that elision is now only the
fallback for a long result nothing saved, past 50,000 characters rather than
upstream's 10,000 (see "Tools" in `packages/entoli_core/lib/agent/tools/AGENTS.md`) — and the shell contract `LocalShell` keeps,
which is `local.py`'s; see "Running the commands" in
`packages/entoli_shell/lib/AGENTS.md`. Prompt furniture too: the `cd` prefix rule, the
`<system_information>` block, the `cat <<'EOF'` and `sed -i` examples.

Everything else has diverged, and one divergence is the protocol rather than a
detail. It exits when the model replies with no tool calls — the reply text is
the answer — or when it hits the step limit, which can be turned off under
Settings > LLMs > Turns so only the model's stop or the user ends it. This is
the native API contract
models are trained on (text-only message = finished answer, tool calls =
continue), which works reliably across model sizes. The codebase previously
used mini-swe-agent's `COMPLETE_TASK_AND_SUBMIT_FINAL_OUTPUT` marker as the
termination signal, but that protocol was a forcing function for weak models on
SWE-bench and failed on exactly the small models this app targets: they called
the marker without writing answer text, leaving the sub-agent runner with
nothing to hand back. Upstream still holds the opposite rule — a reply with no
tool call
is a format error it retries — so the one behaviour the old name would have
predicted is the one this does backwards.

The exceptions are work known to be unfinished, by the plan, by a tool or by
the provider. Before a reply with no tool call ends the turn, and while no goal
stands, the loop reads the plan once (`PlanStop.read`: its state first, then
`PLAN.md`, then the state again, so a `/plan pause` or `/plan clear` mid-turn
is read here): where `PLAN.md` has work left and the plan is active — approved
and its work taken, or with no record, a task in progress — the plan's
tasks-left note is the first answer, where the turn was handed the plan's
tools; `plan_done` says what is left. Failing that, the loop asks the tools it
offered (`AgentTool.beforeStop`), and failing them reads the reply's
`LlmStop`; the first answer goes in as a `<system-notification>` steer and the
turn carries on — at most `maxStopNudges` (two) times a turn, and never on the
last step: the budget is the loop's, what is unfinished is the plan's, the
tool's or the provider's. A model that stopped to report progress was the "why
did you stop?" every long task ended in; one that means to stop still can, and
one that needs the user asks with `ask_user`. See "The plan" in
`packages/entoli_core/lib/agent/tools/AGENTS.md`.

The provider's is `LlmStop.unfinished`: a reply the model itself labelled as
not its answer. Only Codex CLI can say so — its messages carry a `phase`, and
a turn that ends on `commentary` ended on what the model was about to do,
which Codex itself takes as the end. No other API labels its words, and
nothing guesses it from the words: a model that announces work and stops is
the prompt's to prevent ("Finishing a turn" says a reply either acts or ends).

Past those, a goal. Where the chat has an active one (see "Goals" in
`packages/entoli_core/lib/model/goals.md`) — the one work a stop reads, since a
goal that is active takes it over from the plan's tasks-left note — the stop is
put to `GoalReviewer`:
one call, no tools, a text digest of the conversation's last 40,000 characters —
text because the reviewer may be another provider, and a transcript of tool
calls it was never offered is a request some refuse. The model is the classifier
model where one is set, as Claude Code's reviewer is a small fast model, else
the turn's own, as OpenCode's is. Short of the goal, the reason and the next
step go in as a `<system-notification>` steer and the turn carries on; met or
blocked goes out as a `GoalEvent` — the room logs it, the turn never writes the
goal — and the turn ends. A send-back is not one of `maxStopNudges`: the step
limit, when set, is what bounds them, each being a step, and the last step is
never sent back. Off, they run until the goal settles or the user stops the
turn. A review with no usable verdict ends the turn as a stop did before goals,
and leaves the goal active. The goal is read again after the review, so a pause
the user made while the reviewer read stands.

How a reply ended is `LlmStop`, one vocabulary that each client maps its own
wire word into (`stopOf` on `OpenAiClient`, `AnthropicEventReader` and
`ChannelGeneration`); a word a client does not know is logged and read as an
answer.

Two endings are not answers at all. A reply cut off at its length limit
(`truncated`) or refused by the provider (`refused`) runs none of its calls —
a cut-off reply's last may be half its arguments — and the turn ends with an
error: `TurnEnd.error`, which the chat offers to Continue, carrying on from the
text that did arrive. Neither is retryable, so the automatic retry rounds leave
it alone: the same request meets the same limit, or the same refusal. A cut-off
under the user's cap names the cap and where to raise it; see "How long a
reply may be" in `packages/entoli_core/lib/agent/llm/AGENTS.md`.

What is not upstream's at all, and it is most of this directory: cost tracking
and the cost limit that is upstream's real budget (this counts steps instead),
the format-error machinery, the trajectory serialization, and litellm — `llm/`
is a thousand lines of streaming HTTP clients where upstream makes one blocking
call. Nor sub-agents, `ask_user`, web search, approval modes, sessions that
outlive a turn, resume, or the projection.

Ported rather than embedded because none of the ways of running the real Python
meet "no external setup": `flutter_python_bridge` shells out to the system
`python3` on desktop, Chaquopy is Android-only, and
litellm — how upstream reaches a provider at all — has native dependencies none
of them can build. The loop is about a hundred lines of actual logic; the model
clients are the large half of the work.

The prompts live in `templates.dart`, adapted from upstream's `mini.yaml` for a
conversation: upstream runs one task and exits, this is asked something else
once the turn is over. `templates.dart` is text, below the tools, which use
it; the system prompt's assembly, which lists the tools a turn is offered, is
`system_prompt.dart`, above the registry. A turn's prose streams into the bubble
as `TextDelta`, its commands become tool labels, and a no-tool-call reply ends
the turn.

## Running a command yourself

See `packages/entoli_core/lib/agent/loop-bypass.md` — "Running a command
yourself". Read it when changing the `!` bypass or stopping a turn.
