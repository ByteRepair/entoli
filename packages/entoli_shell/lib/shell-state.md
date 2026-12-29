# The chat's shell state

**Each command is a shell of its own, and the chat's state is what its trap
wrote down.** A fresh subshell per command with nothing kept made a `cd` or an
`export` a private joke: the model moved the shell in one command, and the next
was back in the workspace having heard nothing. The chat still keeps that
state, but in a directory of its workspace now — `.entoli-shell/cwd` and
`.entoli-shell/env` (`export -p` text) — because a command is a process that
ends: one run's output goes to a job's log and its call may be left running,
so the shell cannot be a process every later command queues behind. The script
sources what is there and `cd`s to it; an `EXIT` trap writes both back, and an
`INT` trap writes them and exits 130. A guest's standing directory is a guest
path, kept and restored the same way. `restart` drops both; a change in what
the shell runs under (its driver's command or the composed environment) drops
what was exported, as a respawn used to. A sandboxed run follows and reports
the directory but keeps its exports its own, and a sub-agent's one-shot keeps
neither. `Shell.standingIn` and the composer's bar read the same directory.

A command that moved the shell records the directory it left it in, on the
result as a fact, and the projection words the change into a note the model
reads — the note is derived at wording time from the fact the part carries, not
baked into the output, so a reload words what the live turn did and the output
stays what the command printed. It tracks the directory across the turn's
commands and notes a move once it has been told where the shell is standing; the
turn's opening move is un-noted, the model having run the `cd` itself. The
composer's bar watches the same directory live while a `!` command is being
typed, and a tap copies it out.

What a shell is spawned with — its command and environment — is fingerprinted
in `.entoli-shell/fingerprint`, and a change drops what commands exported, as a
respawn used to: a variable added in settings, or a Linux installed or deleted,
reaches the next command rather than the next launch — the first one after the
app starts too, since the fingerprint is on disk.

**A sandboxed command still moves the chat.** A confined run (see "Approvals"
in `packages/entoli_core/lib/agent/approvals.md`) follows and reports the chat's
directory, and keeps its exports its own — which is what the tool description
says. It starts where the chat stands (`Shell.standingIn`, read from `.entoli-shell/cwd`)
and its trap writes where it finished to its token's file, which the shell takes
as the chat's standing directory when the run ends. A guest's `pwd` is a guest
path, and is kept and restored the same way.

Sub-agents run `oneShot` instead: a fresh subshell per command, no state, no
sharing. A fan-out of workers wants concurrency rather than a terminal, and a
shell they all `cd` around is as many races as there are of them. The flag
reaches the shell and the prompt and the tool description together, so the model
is not told a state it cannot keep.
