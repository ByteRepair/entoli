# Questions in detail

The detail behind "Questions" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — `ask_user`, the answers'
format, the typed answer and the panel. Read it when changing them.

## Questions

`ask_user` is the one tool that runs nothing: the model puts questions to the
user and the turn waits. Offered with or without a shell — a turn with none
cannot run a command, but it can still ask — which is why the tools are offered
per turn and `unknownTool` is told what was on offer rather than assuming
`bash`.

The call and its answers are an ordinary call/result pair, so `conv.jsonl` keeps
them with no new part type in it, a rewind carries them like anything else, and
the chat draws an answered question back out of what was persisted.
`AskActivity` (`packages/entoli_core/lib/transcript/activities/ask.dart`) is
that: the question on a label, the answers behind the drawer, parsed once and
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
