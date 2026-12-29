# The sandbox and its grants

See "Approvals in detail" in `approvals.md`. What a confined command runs
with, and the folders the sandbox is granted by default. The rules' sandbox
half and the turn's grant are in `approvals-rules.md`, "The rules and the
policy".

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
