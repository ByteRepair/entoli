# Background jobs in detail

The detail behind "Background jobs" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — `background: true`, the job's
log, the blocking job and how one ends. Read it when changing them.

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
blocking job is drawn in the reply, not as a pill. `ShellJob.description` is
the call's own `description`, the model's words for the command; the pill
names the job by it, or by the command where it gave none.

Offered where `Shell.canRunInBackground` (the machine's shell, a guest under
proot included), never to a sub-agent: nobody would hear how its job ended. The
chat page draws them as pills and in the reply; see "What is running, on screen"
in `packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.
