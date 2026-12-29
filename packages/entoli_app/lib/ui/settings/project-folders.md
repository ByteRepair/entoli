# Work folders and the project folder

## Work folders

A project's settings page has a **Work folders** section: the folders outside
the workspaces that every turn in the project may write to, granted before
any turn so nobody has to be there to answer for them. It is what Claude
Code gets from being opened in a folder. A chat working in a repository
elsewhere on the machine otherwise left the sandbox once a command and
waited on a banner each time, and a turn left running while the user was away
was refused outright.

It is no new store. The rows are the project's `writableDirs` in
`project.json`, the list an `add_directory` "always for this project"
answer already extends. So a folder granted on a banner shows here, one removed
here is gone from the next call (the policy is read per call), and the
sandbox, the approval gate and the file tools all read it through the policy
as they always have. The list stays in `project.json` although it holds this
machine's paths, unlike `instruction_files.json`. The field was already there,
moving it would cost a migration, and a path that reaches another machine by
backup or sync names a folder that is not there, which grants nothing (below).

A folder comes from the platform's picker (`FilePicker.folder`, in
`entoli_files`) and is never typed. It is refused, with a notice, by
`refuseFolder` in `packages/entoli_core/lib/model/work_folders.dart`, the one
test any grant takes, `add_directory`'s banner included. It refuses a path that
is not a directory, the root, the home or anything holding it, the app's own
data tree (the data directory, anything under it, or anything holding it), and
anything holding the project's workspace. A row whose folder that test now
refuses says why under its path (`FolderRefusal.row`). The commonest case is
"Missing on this device", a folder that has disappeared or arrived by sync from
another machine. The turn drops such a folder from its policy as well, so it
grants nothing and a command cannot recreate it under the grant. Rows are the
shared `EditableRow`, with no tap, since a folder is only added and removed.

The folders the sandbox grants by default — the temp folders, the caches, the
toolchains' stores, a repository's `.git` — are not rows here. They are the
app's, not the user's additions, so each is a toggle beside the Sandbox
switch (a `SandboxGrant`; see "Approvals" in
`packages/entoli_core/lib/agent/approvals.md`), on unless turned off.

It is drawn only where the paths are this device's and the sandbox is what
they open. It is not drawn for a paired device's project, whose folders a
picker here cannot name. Nor is it drawn where the picked driver's
`Confinement` does not enforce the sandbox: a Windows build whose host has no
MXC support (`Confinement.none`), phones, and a Linux guest.

## Project folder

A project's settings page has a **Project folder**: the one folder on this
machine the project's work is in, usually the user's own checkout. Where a work
folder only grants writes, this says where the work is. It is
`projectFolder` in `project.json`, picked and refused the way a work folder
is, and a project's own: the default project's is not inherited. A turn reads
it as a `ProjectFolder` (`packages/entoli_core/lib/model/project_folder.dart`),
sealed: a `RepositoryFolder` or a `PlainFolder`, or none where this machine has
no directory at that path, as with one synced or restored from another. That
one object rides on `TurnSettings`, and the grant, the prompt and the AGENTS.md
all ask it. It replaced writing "the project lives in ~/x" into the project's
AGENTS.md.

**Each place has one owner.** The folder is the user's, and changes to the
project are the result. The chat workspace is the chat's: scratch, downloads,
reports, and its worktree. The project workspace holds what outlives a chat.
The shell still starts in the chat workspace, so a relative scratch write
cannot land in the user's repository.

What it does to a turn:

- **It is granted** like a work folder, added to the policy's `writableDirs`
  rather than copied into the stored list, so clearing it takes the grant
  away. Where the folder is itself a worktree, the repository's git directory
  outside it is granted too, read from its `.git` file
  (`repositoryGitDir`).
- **It is named** in a "Project folder" section of the turn prompt, beside Work
  folders and whether or not anything is confined. For a git repository the
  agent is told to make a worktree in its chat workspace
  (`<workspace>/worktree`, branch `entoli/<first 8 of the chat id>`) and work
  there, and to work in the checkout only when the user asks. That is guidance,
  not enforcement: the checkout stays writable, since "edit it in place" is a
  request the user is free to make. A folder that is not a repository is worked
  on in place.
- **Its root AGENTS.md is read up front**, after the project's own, labelled as
  the nested walk would label it (see "Workspace instructions" in
  `packages/entoli_core/lib/agent/memory/AGENTS.md`).

**The agent makes the worktree and the app removes it.** One per chat, so two
chats running at once do not collide. Making one up front would cost every
chat a checkout, and only the agent knows what to branch from. `Worktree`
(`packages/entoli_core/lib/model/worktree.dart`) finds them from the
workspace side: a directory under it whose `.git` is a file naming an entry in
some repository's `worktrees/` is one, and that file is the only record of
which chat made it. So a path the agent chose is caught, and so is a worktree
of a folder the project has since changed or cleared. Going by the setting
would miss both.

- **On delete** (`ChatRepository.deleteChat`, which the expiry sweep and
  delete-all go through, and `deleteProject`) each is repaired and then
  force-removed before the workspace goes. Uncommitted work goes with it, with
  no warning, as in Claude Code. The branch is kept. Where git refuses, that
  worktree's own entry is deleted, a prune of one: a full `git worktree prune`
  would also take the user's own stale worktrees.
- **On a move** (`moveChat`) each is repaired where it went. Left alone, git
  takes a moved worktree for stale, and a prune or a `git gc` would drop it.

Every failure is logged and none holds up the move or the delete.

**Whether there is a folder at all is the shell driver's answer**, per
project, since a project's driver is. `Shell.projectFolders` serves the
`ProjectFolders` port (`project_folder.dart`), `none()` unless the driver
supplies one, and only the desktops' host driver does: `HostProjectFolders` in
`entoli_shell`, Windows included. A guest or a phone gets no settings row, no
grant, no prompt section, no AGENTS.md and no git run.
