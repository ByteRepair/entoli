# The interrupt, and its escalation

How a stop reaches the guest, the live output a run carries, the hangup behind
it and the worker each run owns. See `ish.md` for the emulator overview.

`IshShell` delivers a stop on the calling isolate, not through the worker:
the worker parks in a run's poll/read loop for the whole of the command, so
a message to it would queue behind the run it is meant to end. The bridge's
`ish_session_interrupt` is a `send_group_signal` to the shell's process
group — every init child is its own session leader, so the group is the
shell and the command it runs, the Ctrl-C LocalShell sends; looked up under
`pids_lock` by the guest pid, never a task pointer that dies with the shell,
and honoured by the guest's interpreter threads at their next scheduling
point — so a direct FFI call over the session handle's address (which
`init`'s answer carries to the caller) is the same call, delivered on time.

Output rides the loop as it happens: every read the worker makes is resolved
by [IshRunBuffer] — the marker parse, the bridge's own C until now — and
what cannot be marker text goes to the run's watch at once, so a command's
output appears in the chat while it runs, the contract the host shell keeps.
The marker's parse is the suite's now (`ish_session_test.dart` pins it over
a fake transport at byte level, splits included), and the reply keeps the
bridge's 64 KiB head cap for what the model sees. The loop still parks
between chunks, which is what makes a message-queued stop wrong.

A guest that ignores the SIGINT is answered a second later by its
escalation, `ish_session_hangup`: SIGKILL to the group, and one byte
dropped into a wake pipe the run polls beside its stdout. The byte is what
returns the worker: a child that left the group can hold the guest's write
end for its own life — without the byte, a hung-up run would wait on the
child rather than on the second. The read end is not closed there: the
worker may be reading it, and a close from another thread hands its number
to the next open. The run returns "did not complete" and hands teardown back
to the queued destroy, which closes every pipe end. A session closed with a
run still pending is hung up first, for the same reason a stop is not
posted: the destroy would otherwise queue behind the run.

A run the guest answers within the second — the SIGINT honoured, rc 130 —
leaves the session standing, cd and exports with it. On a timeout that is a
deliberate split from LocalShell, whose escalation kills the group once the
shell has answered the interrupt, to reach what ignored it; the guest's
session state is worth the survivors here, and the one-shot (no session
state to keep) escalates whichever way, LocalShell's side. For a stop the
contract is the same one LocalShell keeps: the escalation answers a run
still pending at the second, and nothing else.

The session and one-shot logic over this seam is pinned by
`packages/entoli_shell/test/ish_session_test.dart` over a fake transport; that
a real guest honours the 130, that a hangup unblocks the loop, and that output
arrives live is the simulator's hand-run, like the wire — witnessed on this
build: the stop ends a running command at once, the escalation answers a
SIGINT-ignoring one on its second, and output reaches the chat while the
command still runs.

The worker itself is spawned single-flighted (`IshWorker._ensure`), which is
also where the review's spawn race died, and it fails every pending reply
when it dies so a crashed FFI call cannot leave a turn hanging. Every
session and every one-shot run
owns a worker of its own, so one chat's command does not wait on another
chat's — what the emulator serializes for them is only the boot itself
(`IshWorker._ops`), since the bridge's boot and binds are the C
state two isolates could reach at once; the runs stay parallel, each
interpreter being its own task.
