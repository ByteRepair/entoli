# Work folders and the grant nudge

See "Approvals in detail" in `approvals.md`. `add_directory`, a project's
work folders, and the note that steers the model toward a grant.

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
