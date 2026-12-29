# Leaving the sandbox, and what it refused

See "Approvals in detail" in `approvals.md`. The exits the model can ask
for — `network` and `unsandboxed` — and how a denial is read off the kernel's
own error.

**Leaving the sandbox is something the model asks for.** Where the
environment enforces one, `bash` carries an argument per exit
(`BashTool.exits`; a sub-agent's is `network` alone). `network` is judged as
the command it is: an allow rule covers it, a rule's network grant already
gives it, a `webfetch` rule covers a plain fetch, `never` runs it, its banner
is "Run with network access?" (`ToolApproval.network`), and its "always"
writes the ordinary allow rule with the network grant. On
Linux a command's localhost is its own, so reaching a server another command
started takes `network` on both. `unsandboxed`'s description says what a sandboxed write outside the grant looks like
when it fails, and what each way out is for: work that keeps writing in one
folder — a repository, a worktree, a build directory — is `add_directory` on
it once, and `unsandboxed` is the one-off (installers, container tools,
setuid programs). A chat working in a repository outside the workspace that
read only the second answered 72 banners and called `add_directory` never,
the description being all it had. The gate treats an `unsandboxed` call as
part of the call — an
allow rule and the read-only check do not cover it, a no-sandbox rule for
every segment does, and the rest goes to the mode: the classifier in auto
mode,
the banner in ask mode ("Run outside the sandbox?", `ToolApproval.unsandboxed`),
and a refusal in never mode, where the sandbox is the one guard an unwatched
turn has. Its "always" writes a no-sandbox rule for the command's leading
words with no decision of its own, so the asking stays with whatever already
decides it. Rootless podman cannot run under Landlock at all (joining its
pause process means opening another process's namespace, which Landlock
refuses), so no folder grant could have been the answer there. Old results
carry a `rerun` decision, still worded so their logs read.

**What the sandbox refused is read off the kernel's own error**
(`packages/entoli_core/lib/model/sandbox_denials.dart`), since no enforcer
reports a denial to anyone. Seatbelt logs none for a `sandbox-exec` profile
nested under another sandbox (checked: neither `(debug deny)` nor `log show
--info --debug` shows one, and `(with report)` is refused on a deny), and a `log
show` over the run's window costs a second or two on every failing command.
Landlock logs nothing, and its helper has exec'd the command before the write
happens, so it has nothing to report either, and MXC leaves the OS's error on
the tool's own output. What they leave is the error, printed by whatever made
the call: Seatbelt's EPERM ("Operation not permitted"), Landlock's EACCES
("Permission denied") and Windows's `Access is denied` (ERROR_ACCESS_DENIED;
MSYS tools print the POSIX wording). The output is read for those lines where
the confined run ends, in `LocalShell`'s one-shot run, so every run under a
sandbox reports them on its `ShellResult` — the model's command and a
background job alike — and output with none of those errors is answered before
anything is resolved. The path is the quoted string on the line, or the field
just before the error, must hold a slash or backslash (a bare name is a
program, as in `execvp() of 'ps'`), and counts only if it is outside
`CommandSandbox.writes` — the one list the helpers grant from — resolved
through symlinks as Seatbelt resolves them, outside the read-only directories,
whose EACCES is the app's file modes, and outside `/dev`, a device being no
folder to grant (Windows device paths are `\\.\…`, also left out). That is the OS's error, not
the model's words. What it finds is the result's `violations`, at most five,
which the observation words as "Denied by the sandbox" beside the output and the
activity draws under "Sandbox": the model is told the failure was the sandbox's,
which it cannot tell from the error alone. A command that merely failed — a
test, a `grep` with no match — has none.
