# Approvals in detail

The measurements, the classifier's prompt, the sandbox's grants, exits and
denials. Read it when changing the approval gate, the classifier, the sandbox
or how a denial is read.

`approveMode` (`meta.json` over `settings.json`) is part of the policy the
gate reads at every call (see "The policy is read, not held" below), so a
mode changed while a turn runs decides its next call. A turn that keeps a
mode of its own passes it to `BuiltinAgent`, and that wins. A sub-agent runs
under the chat's mode, and its banner is shown in the chat, naming it. Three
modes: `ask` (every command waits for the banner), `auto` (a sandboxed command
runs, and a classifier model decides allow/ask/deny on the rest), `never` (run
everything). An older file's `approveCommands` bool migrates: `true` → `ask`,
`false` → `never`.

**What the sandbox holds is not judged.** In `auto` a confined command runs
with no classifier and no banner, whatever it looks like
(`PermissionSource.sandbox`): the system keeps its writes to the grant, its
network to localhost and its signals to its own processes, and no reading of
its text could promise as much. What is judged is the exit the agent asks for
(`SandboxExit`, `packages/entoli_core/lib/model/sandbox_exit.dart`): `bash`'s
`network`, its writes still confined, and `unsandboxed`, no sandbox at all. It
used to judge every command the parse could not prove read-only, and in one
project's chats that was 130 banners, nearly all for `sed -n` and `git diff`:
the user stopped reading and allowed everything, which is worse than not
asking. What this accepts is that a command can destroy what is inside the
grant (`git reset --hard` in a work folder) with nobody asked.

A phone is no exception: its commands run in the app's own Linux and the OS
holds the whole app (`Shell.heldByOs`), so they run the same way. That sandbox
leaves the network open and, on iOS, the app's data in reach, with no exit to
ask for, so only a deny or an ask rule stops a push there.

What runs a confined command, and the helpers that enforce it, are
`entoli_shell`'s: see "Running the commands" in
`packages/entoli_shell/lib/AGENTS.md`.

Before the mode, the **rules** decide. `PermissionRule`
(`packages/entoli_core/lib/model/permission.dart`) names a tool, a pattern and
a decision, and the tiers merge chat over project over app (`meta.json`'s
`permissions`, `project.json`'s, the default project's); deny outranks ask
outranks allow whatever tier wrote it.

**A command is matched by its words, not its text.** The parse splits it at
its top-level operators into segments, and each segment is matched as
`plainCommand`'s words joined — its redirects already left out — so
`podman ps 2>&1 | head` is the segments `podman ps` and `head`, and nothing in
a pattern has to know shell syntax: `*` is anything, a trailing ` *` also
covers the bare command, and braces name alternatives (`{podman,toolbox} *`;
not `|`, which is the pipe, nor a bare comma, which arguments carry). Every
segment must find an allow, so a compound whose tail no rule covers is not
allowed by its head. A segment whose words are not plain text — an
expansion, a substitution — is matched by no rule.

**A deny or an ask rule holds where the parse cannot read.** Under a sandbox
nothing after the rules would judge the command, so `rulesMayMatch` asks
whether one could match any command in it (`commandHeads`: inside a loop or a
substitution too), reading an expansion as anything: with a deny on `rm *`,
`do rm $f` is refused and `do head $f` is not. The refusal tells the model to
write the command so the rule can read it; an ask rule raises the banner, but
in `never`, where an unattended turn would wait on it forever. An allow rule has
no such reading: it needs the words. On a phone, whose sandbox leaves the
network open, and for a call granted it, the `webfetch` rules are read over a
command's fetchers the same way (`fetchRulesMayMatch`).

**The policy is read, not held.** The repository hands a turn a
`PolicyReader` (`TurnSettings.policy`), and the agent calls it at every gated
call: a rule saved from a settings page while a turn runs, or written by a
banner's "always", covers the turn's next call with nothing pushed anywhere.
It is cheap — the project files are held in memory — and the agent reads `~`
in a rule's writes, a file tool's pattern and the `writableDirs` with its
own file-tool resolver, so a rule is in the words of the path it meets,
guest or host. A sub-agent is handed the same reader.

A rule answers two questions, separately: its `decision` is whether a match
is asked about, `unconfined`, `network` and `writes` what a matching `bash`
run may touch — no Landlock at all, the network beyond localhost, or extra
directories beside the turn's grant. Either may stand alone: `decision` is
optional, so "ask, but run podman unconfined" is one rule. They are separate
because an allow stops the asking, and the sandbox matters most for exactly
the runs nobody watches. The sandbox half applies to the commands the rule
matches and no others (`rulesSandbox`): a run is unconfined or networked
where every segment that could use the freedom matches a rule granting it —
a segment the parse proves reads only (`podman ps | head`) has nothing to use
that freedom for and does not hold it back, and at least one segment must
match — and `writes` are the union of the matched rules'. The turn's grant is
the chat's workspace, its tmp, the project's workspace beside it, and the
tiers' `writableDirs`.

Beside those, the grants ordinary work needs and a user should never have
had to make, each a `SandboxGrant`
(`packages/entoli_core/lib/model/sandbox_grant.dart`): on unless switched off,
per project over the default project's (`sandboxTemps`, `sandboxCaches`,
`sandboxToolchains`, `sandboxGit` in `project.json`), and drawn as their own
toggles on Terminal > Permissions and a project's page rather than as work
folders, being the app's defaults and not the user's additions. The policy
carries the ones on (`StandingPermissions.grants`). Each goes into the sandbox's
`extraWrites` from `_sandboxFor` (`packages/entoli_shell/lib/sandbox_grants.dart` finds
the folders), so a `CommandSandbox` is always the whole write set and a helper
renders it and adds nothing of its own. The sandbox is there to bound the damage
a turn can do, not to stop it working: every grant that was missing sent the
model out of the sandbox altogether, which grants everything. **The system's
temp folders** (`systemTemps`): on macOS `/private/tmp` and the per-user folder
`getconf DARWIN_USER_TEMP_DIR` names (Seatbelt's helper resolves it to the real
path, like every grant), on Linux `/tmp` and `/var/tmp` where they exist, and
nothing elsewhere. Found once per process as a future the gate starts before its
policy read, so parallel sub-agents' first commands share one `getconf`.
`TMPDIR` still names the chat's `.entoli-tmp`, and a program that honours it
writes there; the grant is for the ones that do not. macOS's `mktemp` asks
`_CS_DARWIN_USER_TEMP_DIR` before `TMPDIR` (its manual says so), so it failed
whatever `TMPDIR` said, meson's compiler check with it; the system's bash 3.2
never reads `TMPDIR` for a here document — it tries `/var/tmp`, `/tmp`, then the
working directory — so `python3 - <<'EOF'` worked in the workspace and failed
after a `cd` out of it. `TMPDIR` reached every one of those commands; they did
not ask it. **The cost is accepted, and it is this**: those folders are shared
with every program the user runs, so a confined command can overwrite or delete
another app's temp files there. The alternative was a stream of failures in
ordinary tools, each one sending the model out of the sandbox altogether, which
grants far more. The phones and the guests change nothing: a phone's host
shell is inside the app's own OS sandbox, and a guest Linux (proot, iSH) has
its own `/tmp` inside the rootfs. Windows's are `%TEMP%`, `%TMP%` and
`%SystemRoot%\Temp`, where they exist.

**The toolchain caches** under the machine
user's home that exist, looked up once per turn — `~/.cache`,
`~/Library/Caches`, Xcode's DerivedData, `~/.pub-cache`, `~/.npm`, `~/.gradle`,
Cargo's registry, Go's module cache and their kin, the variables that move them,
and the `bin/cache` of the Flutter SDK on `PATH`, resolved through Homebrew's
link, where every `flutter` run stamps its engine. Without them `flutter test`
died before it ran a test and the only way on was leaving the sandbox entirely,
which grants everything a cache does not need. The cost is that a confined
command can write a cache a later build reads; that is the bargain every build
tool's sandbox makes. **The toolchains' stores** (`findToolchainHomes`): uv's
interpreters and tool environments and rustup's toolchains, which a `uv run
--python 3.12` or a new target downloads into. Nothing on `PATH` is granted —
`~/.cargo/bin`, nvm's, pyenv's or Bun's homes — since a program a command
swapped there would be run later by the user, unsandboxed; an install onto
`PATH` still leaves the sandbox and is judged. **A repository's git directory**
(`repositoryGitDirs`): for each place the command works — where it stands, each
`cd` and each `git -C` in its plain words (`commandDirs`) — the repository's
`.git`, or for a worktree its repository's, read off the `.git` file and its
`commondir` rather than by running git, so a commit lands anywhere; the
repository's own files stay read-only. Its hooks and config are inside it and
are not carved out, since Landlock cannot except a path from a grant and
`git push -u` writes the config: a confined command can leave a hook that git
runs later outside the sandbox. A setuid
program such as `/bin/ps` cannot be exec'd under Seatbelt at all, whatever the
profile says, and the `unsandboxed` argument's description says so and points at
`pgrep`.

**The rules are policy; the terminal environment enforces them or says it
does not.** The rules, their sandbox half and the switch below are set
globally and per project whatever runs the commands, and they stay set when
the environment changes. The approval half is the app's own gate and holds
everywhere, the classifier with it; the sandbox half is the driver's to
enforce, and a host desktop can (their `sandboxHelper`): Linux's under
Landlock (`packages/entoli_shell/lib/landlock.dart`), macOS's under Seatbelt's
`sandbox-exec` (`packages/entoli_shell/lib/seatbelt.dart`) and Windows's under
MXC's ProcessContainer (`packages/entoli_shell/lib/windows_sandbox.dart`, the
executor `wxc-exec.exe` built with its telemetry removed by
`ByteRepair/windows-sandbox`) — a phone needs none, its app sandbox being the
OS's. Each is the same ruleset — read everywhere, write only the grant, reach
localhost alone unless `CommandSandbox.network`, signal only its own processes,
and use nothing outside that would act for it — and none changes a live one:
every confined command is its own subshell with a profile built from that
command's `CommandSandbox`, which is how a grant made mid-chat reaches the next
command. Seatbelt matches the path the kernel resolved, so its helper resolves
symlinks (`/tmp`, `/var`) before granting, and passes the paths as `-D`
parameters so no directory name is ever SBPL source. Windows asks its host
once, with `wxc-exec --probe`, whether the build runs the sandbox at all; a
host without MXC's PSEC updates stays `Confinement.none`. Every environment
declares which it is as a
`Confinement` (`packages/entoli_core/lib/model/confinement.dart`), and the
Terminal page's status card says whether the picked one enforces; where it
does not, the sandbox's controls are not drawn. A new enforcer
is a new `SandboxHelper` and a `Confinement` that says so — not a change to the
rules.

The sandbox itself is a setting, `sandbox` in `project.json` and in a chat's
`meta.json`: the default project's is the app's answer, a project's own
overrides it, a chat's own overrides that, and unset is on.
Off, the gate's sandbox is null for the whole turn and its sub-agents, and
`auto` judges every command the parse cannot prove reads only, as it does
where no helper is there.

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

**A `bash` result steers toward the grant** (`tools/grant_nudge.dart`) on
two signals. One is a sandbox refusal: the note names the denied path's
folder, the nearest directory of it that exists. The other is a second
`unsandboxed` request for one folder in a turn (the first is the one-off the
argument is for), whose folder is where the command's leading `cd` goes,
where the shell was left, or where it stood before. Either is widened to the
nearest directory above it with a `.git` short of the home
(`repositoryRootOf`, the walk the instruction files and a worktree's git
directory share), since a build writes across the tree. It rides
`ToolResult.notes`, names each folder once a turn, and is left off where
`add_directory` is not the turn's to call (`grantsDirectories`:
`AgentTool.handed`, the predicate the tool list is built from), or would be
refused by the tool itself: `refuseFolder`
(`packages/entoli_core/lib/model/work_folders.dart`) answers for both, so the
note never names a folder `add_directory` turns away. A banner the user denied
gets none, being their answer; a classifier's or a rule's refusal is not theirs,
and still gets one.

The two "always" banner answers on an ordinary banner write the derived rule:
`ruleFromApproval` reads the command's leading words, the file's directory or
the fetch's host, and the repository persists it to the tier the answer
named before the answer reaches the turn.

The directory grant is `add_directory`
(`packages/entoli_core/lib/agent/tools/directory_tools.dart`): the model's ask
for write access to a directory outside the workspaces, and its banner — the
ordinary one less its plain Allow — is the whole grant. The model asks because
the work there recurs, whether the user named the folder or the task led there;
a mirrored chat, which has no always answers, keeps a this-turn grant. An always
answer reaches the repository with the directory in `deniedDirs`, so it lands in
the named tier's `writableDirs` and no rule is written. `writable_directories`
lists the workspaces and what was granted beside them. The file tools read the
same list — `outsideWorkspaces` carries the turn's writable set — so a granted
directory behaves the same by command or by file tool; and auto mode's
classifier is handed it as `alsoWritable`, beside the project workspace. What
may be granted at all is one test, `refuseFolder` in
`packages/entoli_core/lib/model/work_folders.dart`, which the settings page's
work folders take too. A grant must be a directory that is not the root, not the
home or a folder holding it, and not a folder holding the workspaces. The app's
data directory refuses in both directions: anything beneath it, or anything
containing it, would make the app's own settings, secrets and chats writable
from inside its own permit. The tool's door refuses before any banner, and the
repository drops data-tree paths from an "always" answer. The tool rides `ask`
and runs top-level only, having nobody to answer the banner otherwise.

**A project's work folders are the same list, granted up front.** The project
tier's `writableDirs` is what its settings page shows as "Work folders" (see
"Work folders" in `packages/entoli_app/lib/ui/settings/AGENTS.md`), so a folder
put there before any turn is in the sandbox's grant, Seatbelt's, Landlock's and
MXC's alike. It also counts as inside the sandbox for the gate's question of whether a
call leaves it, and for the classifier's `alsoWritable`, from the first call. No
banner is needed, so nothing is refused for want of someone to answer it. The
repository merges the tiers' lists once, without duplicates. The agent then
hands its gate the policy less what grants nothing here (`grantsNow`:
`refuseFolder` refuses it, so a folder gone from this machine grants nothing,
whatever tier wrote it). Each path is checked once per turn rather than per
call, and a `~` path stands for the gate to resolve. The turn's second system
message names what is left under "## Work folders" (`turnPrompt`'s
`workFolders`), so the model writes there without `unsandboxed` or an
`add_directory` ask. That is read once per turn, and only where the gate
`confines` the turn's commands (the same condition its sandbox is built under).
With the switch off or no helper there is nothing to stay inside, and the
section is absent.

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

The `ApprovalRequestEvent` is emitted *before* the agent waits on it, because
the banner is where the answer comes from. The completer is therefore created
when the event is forwarded, not when it is awaited, and an answer completes it
in place rather than removing it — a user who clicks faster than the loop asks
would otherwise leave it waiting on a completer nobody holds. A turn that ends
with one outstanding denies it.

`ApprovalBanner` carries four actions: Deny, Allow, **Allow in Chat** and
**Allow in Project** — the prompt is where the decision lives, since nobody
opens a settings page to pre-approve each chat. The two always-answers write
the derived rule, which the running turn's next policy read finds. They are
offered where rules are writable — not a mirrored chat, where the banner is
being answered from the other device and the home device's banner asks the
question.

**The deterministic tiers answer before any mode does.** Where the rules
leave a `bash` command uncovered, the parse is consulted per segment, and
every segment must find a cover before anything runs without asking: a
segment the parse proves **non-modifying** (`safe_command.dart` — the
read-only programs, git's read-only subcommands, with `-C` or without, their
guarded write-capable flags, a `sed` whose whole script is one of the printing
commands it lists, the redirects; anything its words cannot name stands
down), or a fetch the network rules cover: a `webfetch` call and a `curl` or
`wget` segment share one decision, and the webfetch banner's standing answer
writes a `webfetch *` rule covering both carriers. What the tiers do not
cover asks, in every mode — a git commit outside the workspaces included,
which a rule answers for where it recurs.

`ApprovalBanner` shows **the call, not the tool**. It named the tool and put the
arguments JSON under it at two lines and an ellipsis, which is a consent dialog
asking to be waved through: what is being agreed to is the command, and the
command was the half that got cut. It sits in mono on a plain surface inside the
banner, selectable so it can be copied into a terminal or a rule, capped at
`ApprovalBanner.mostHeight` and scrolling past it, so a
command of any length is readable without the banner burying the conversation it
is asking about.

Several calls waiting are one banner at a time (`ApprovalPrompts`), since a
stack of them outgrew the page. The way between them is the question panel's:
`PromptPager` and the segments and arrows drawn from it (`prompt_pager.dart`).
Only that is shared. The panel stands in the composer's place and the banner is
a card above it, so each keeps its own frame. The banner stays on the call
being read as others come and go, and one that takes an answered call's place
ignores the second half of a double click.

What it shows is `ToolApproval.argumentsText`, which is the field `ToolCall`
already carried and is now on both. The banner does not parse: `bash` has the
command in a local, `webfetch` has the URL, and `add_directory` the resolved
directory — each one line above the gate call that raises the approval, so the
wording rides with it. Digging
it back out of the JSON in the widget was the first version, and it meant a list
of argument names — `command`, `url` — kept in a widget file, describing tools
it is nowhere near. The raw JSON stays as the fallback for a tool that words
nothing, which is what a `ToolActivity`'s default detail does with the same
field.

It is its own file rather than the end of `message_bubble.dart`, where it used
to live: it is not a message, and the turn is what is asking.
