# Running a command yourself

See "The agent loop in detail" in `loop.md`. The `!` bypass, the part it
writes, and stopping a turn.

## Running a command yourself

A message that starts with `!` is a command, and `BuiltinBackend._runBypass`
runs it and ends the turn. No model call, no tools, no approval — the user typed
the command, so there is nobody to ask and nothing to classify. The check comes
before the model is resolved, which is what makes `!ls` work in a chat with no
provider configured at all. It runs as a command of the chat's own — the same
state and workspace the agent's commands get, under `maxCommandTimeout` (the
ten minutes a user who typed it is there to stop) — so a `cd` the user ran
stands for the next thing either of them does, and a cwd note lands in the turn
the same way. Stop kills it:
`_RunningTurns` holds a stop callback rather than a `BuiltinAgent`, so a
command's `kill` and an agent's `cancel` are the same thing to it.

`shellBypassCommand` in `packages/entoli_core/lib/model/shell.dart` is the whole
of the syntax, and it lives there rather than beside `skillReference` and
`_mention` because several places read it: this, the composer, the bubble,
`suggestTitle` and `endsUnfinished`. A bare `!` is a command too — an empty one
— so the composer can say what it is about to do from the keystroke that decides
it rather than a word later.

What the turn writes is one `ShellRunPart`, holding the command and the outcome
together. Deliberately not a `ToolCallPart` and its result: nothing called a
tool, and a model reading the conversation back would find itself having chosen
something it never did. The projection words it as an assistant message
instead — `shellRunTranscript`, which is `observation` with a sentence over it
saying who ran it — so the model sees the command and the exit code without
being told it made the call. As the user it would be two user messages in a row,
which not every provider accepts.

The live session is filled through `projectionOf`, which is by now what every
turn does — this one is unusual only in that the app wrote the reply rather than
a model. It gets the prompt message itself and builds the reply beside it, so
what the model is holding now and what a reload would build out of the log
cannot be two different conversations. The reply it builds carries no id,
because the projection does not read one; everything it does read — the date, an
attachment's bytes, what a `/skill` stood for — is on the prompt, which is the
message being logged. See "The projection" in `packages/entoli_core/lib/model/projection.md`.

**Stopping a turn waits for it to end.** `abort` kills, then waits for each
turn to forward the killed command's result — the `!` turn's `ShellRunPart`,
the agent's tool result — and wind down, with no timeout. A turn given up on
after a grace kept running, and its last write to the chat's session landed
under the next turn, which then crashed on a session shorter than the one it
started with. So every wait in a turn answers the stop. The stop is a signal
the turn registers before it does anything, so the agent, the command and the
sub-agents revived ahead of the agent all hear one sent before they existed.
The command is killed, and a model call and a retry's wait are dropped rather
than waited on, since a model thinking in silence sends no chunk to notice the
stop on. A turn being stopped has its own
`DoneEvent` swallowed, so it ends once, and aborted.

**Two things outside these notes ask the same question**, and both would
otherwise send a command to a model. `endsUnfinished` never offers a `!` turn to
be carried on, whatever cut it off (see "Carrying on an interrupted turn" in
`packages/entoli_core/lib/model/resuming.md`).
And `ChatRepository.suggestTitle` names nothing from one (see "Starting a chat,
and naming it" in `packages/entoli_core/lib/model/AGENTS.md`).
