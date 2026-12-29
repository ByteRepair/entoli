# How long a command may run

**How long a command may run is Claude Code's two minutes and ten.**
`BuiltinOptions.commandTimeout` is what a call naming no `timeout` gets, two
minutes, and `maxCommandTimeout` is the most one may name, ten — Claude Code's
120,000 and 600,000 milliseconds, measured. It was three minutes for both, and
the chat that prompted the change had 25 commands hit it, mostly builds and CI
waits. The user's `!` gets the ten: they typed it and are there to stop it.

A command killed at its timeout keeps what it printed — the interrupt hands
back the output so far — and `ShellResult.timedOut` says that is why it
stopped. Here Claude Code and this
part ways on purpose: Claude Code moves a timed-out command to the background
and lets it run, reporting
`Command did not complete within its 120s timeout and was moved to the background (ID: …)`.
A command here could be left running too, now that it is a job of its own, but a
timed-out command is still killed and `bash` adds to its result, where
background jobs are offered, that something that long goes in again with
`background: true` — the model's own bound is what it chose, and a command that
ran past it has already cost the turn the wait. The descriptions say it ahead:
`command`'s that the whole output comes back and is saved past the limit, so
`| tail` buys nothing and a pipeline killed at the timeout loses all `tail` was
holding — 14 of that chat's 21 empty timeouts were pipes into `tail` or `head` —
and `timeout`'s and `background`'s that anything that may outlast the timeout is
a job.
