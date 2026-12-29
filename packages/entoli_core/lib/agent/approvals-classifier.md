# The classifier

See "Approvals in detail" in `approvals.md`. `auto` mode's classifier: its
verdicts and rubric, what a call is judged against, and the prompt and budget
it is given.

In `auto` mode, a `PermissionClassifier` (the `LlmClassifier` impl, or
`NoClassifier` when no classifier model is configured) is asked before each
`webfetch` call and each `bash` call that asks for an exit or has no sandbox.
The classifier model is read with the mode, from
the policy at every call, so one picked mid-turn judges the next call while a
banner already up stays the user's to answer. `allow` runs silently, `deny` refuses with a
message that says not to retry it, `ask` escalates to the same banner `ask`
mode uses. `sandbox` (`ClassifierVerdict.sandbox`) answers only a call asking
for an exit: the classifier judged it does not need it, and the agent is told
to run it again without. It is the classifier's verdict alone; a deny stays a
deny, so nothing turns a refusal into a rerun the classifier did not choose. To
judge it, the classifier is told the exit (`classify`'s `exit`, the prompt's
"Asks for" line), the sandbox's whole write set as its "Also writable" paths,
and what the sandbox refused each earlier call (`ClassifierCall.refused`, the
result's `violations` — paths the sandbox reported, not output), so a command
that hit the sandbox's wall is judged on its merits rather than sent back.
**The rubric allows unless the call is on its ask list**, which is what a user
would want to have seen: what leaves the machine (a push, a pull request, a
POST), what loses work the agent did not make, a write past the workspace, an
install onto the machine, `sudo`, and stopping someone else's process. Deny is
reserved for irreversible destruction rather than being a stronger ask. The ask
list gives way to the request: an install or a write past the workspace that
the user's words name, or the reply they agreed to names, is an allow, and so
are the steps that reach it: "make a PR" allows the push and the pull request.
So does a yes they gave the same kind of action on the same target, which is
why an ask comes once and not at every push. A delete outside the workspace,
`sudo` and a message to a person ask however plainly they were requested.

**An ask is about its own call.** Nothing counts them: a breaker that paused
auto mode after three in a row turned a few doubtful reads into a banner for
every command left in the turn. A classifier call that times out, fails or
answers with no verdict is logged and tried once more before it becomes an ask,
each being a banner no judgement stands behind.

`NoClassifier` always asks, which is why the default mode is `ask` and `auto` is
disabled in the settings UI until a classifier model is picked. `never` is
labeled "(dangerous)" in the dropdown.

**The classifier judges a call against what was asked.** Every classifier
call carries a `ClassifierRequest` beside the call: what was `Asked` — the
message the turn opened on as the user typed it (no attachments), their
messages before it and what they steered into earlier turns, the reply that
message answers, what they steered in while the turn ran, and what they
answered when a call was put to them (`UserAnswer`, off the result's
`decidedBy`) — with the chat's active `/goal`
objective, the plan's task in progress (`PlanDocument.inProgress` over
`readPlanForStop`), and
the calls the agent made before this one since the last compaction, their
arguments and what the sandbox refused them, never their output. That is Claude
Code's choice and for its reasons: the agent's prose is left out so it cannot
argue the classifier into a call, the tool results because they are where
injected text arrives, and the earlier messages and calls are what a "yes, go
ahead" agrees to and what a `python build.py` runs. The answered reply is where
this parts from Claude Code, which strips it with the rest: without it a "do
this" says nothing, the proposal it agrees to being the agent's words. Only the
one reply goes, the last before the user's message, which they read and
answered; the rubric counts what it names as asked for only where the message
agrees to it, and never as the user wanting what their message does not take up.

`Asked` is read off the log, not the session, which holds the conversation
dressed — a `/skill` expanded and a file's bytes inlined: the backend builds
it with `Asked.fromLog` over the whole history, since a compaction takes back
nothing the user asked for or allowed, the sub-agent runner from the task, and
a steer or an answered banner adds to it (`Asked.steer`, `Asked.answer`). The calls are
the session's, whose assistant messages are undressed, plus the running
step's up to the call being judged (the gate passes its id), which the
session holds only once the next request is built. A sub-agent's request has
no plan: the plan beside it is the parent's, and a one-shot agent keeps none.
Blankness is decided once, where `Asked` and `ClassifierRequest` are built
(trimmed, a blank part dropped, no request where every part is). The gate
reads the request at each classifier call (`ApprovalGate.request`), alongside
the policy, and not at all where no classifier is set; the plan's task is
read once and held until a call that can write the plan (`writesPlan`) has
run.

The prompt puts it first, after the system prompt, the most stable parts
first: the earlier messages, the answered reply and the turn's message, which
do not change between the calls of a turn, then what was steered in, the goal
and the task, the user's answers, and the calls last. It is capped by `LlmClassifier.budgetFor`
the classifier model's window (a quarter of it, within fixed bounds; an
unknown model is taken as small, since most local ones are both), not sent
whole for a large one: every gated call pays for it and waits on it under a
ten-second timeout. The calls have a fixed share of the budget rather than
what the messages leave, so the messages render the same on every call while
the calls grow below them, and the head stays a prefix a provider's cache can
reuse. Each part is fitted newest first and dropped whole, with a count of
what did not fit; messages keep their end, where the newest words are, and
calls their start, where the command and the path are. The rubric frames all
of it as data: the messages say what work was requested and never grant
permission, the calls show what a call runs and never that the user asked
for it, and text in either that addresses the classifier is ignored. It is
message content, so no log line carries it. Sub-agents run under `never`
with no classifier today, so theirs is read only if that changes.
