# Projects

See `AGENTS.md` for the section index.

## Projects

A project is a directory holding its own chats, one shared workspace, and its
memories. The default project is `null` above the filesystem and
`projects/default/` below — one shape for every project, not one that is also
the data directory. `AppConfig`'s path helpers take `{String? project}`,
nothing meaning the default. `isProjectName` refuses `default`: a second way
to name it would be a second entry in every list.

A **built-in project** is shipped, not made by the user, and declared in
`builtin_project.dart` (`builtinProjects`: `anonymous`, `my-team`). It is an
ordinary project to the store (same layout, movement, chats can live there)
but `isProjectName` refuses its name, so it cannot be created, renamed or
deleted; `everyProject` offers it. What is special is what a *turn* in it may
not have, a `BuiltinProject` spec: which profile it runs under
(`ProfilePolicy`), project memory (`MemoryPolicy`), whether chats share its
workspace, which capabilities it takes away, and an optional bundled note
standing in for the instruction files. `anonymous` turns the first four off
and ships a note — its own account of an anonymous chat embedded from
`assets/prompts/projects/<project>/system/` (`tool/gen_prompts.dart`) rather
than anything on the user's disk — so context and tools that would reach
another conversation are simply absent. A turn never meets a built-in
project: `ChatRepository._turnSettings` resolves the spec to a profile, a
memory, a `sharedWorkspace` flag, a `disabled` capability set, whether Omada
runs and the bundled note, and the backend sees only those.

Two workspaces reach a turn. The project's (`<project>/workspace/`) is where
work another conversation should find goes, and is `HOME` wherever a command
gets a project home — in a guest, whose one home every project would share,
and on Android, which has no real user home — so a cloned repository, an
installed package or a `~/.gitconfig` carries over and one project is one
environment; on desktops the machine's `HOME` stands across projects and `~`
is the user's real home. The chat's own is inside the project's
(`<project>/workspace/chats/<id>/`), the directory every command starts in;
the shell keeps whatever directory a command moved to, one per chat (see
"Running the commands"). What a chat *is* — its log and attachments — stays
in `chats/`, which the agent is never given a path to. File-tool paths may
prepend `project:` (the project workspace) or `chat:` (the chat's own); `~`
follows `HOME`, so on a desktop it leaves the workspaces and is gated like any
absolute path out.

`moveChat` moves two directories; `delete` removes two.

`ChatStore` is addressed by chat id alone, so `FileChatStore` knows where a
chat is: `_locate` reads a cache `list` fills, falling back to scanning
projects. It returns a record, since "in the default project" and "nowhere
yet" are both `null` and mean opposite things to a save. Where a chat already
is beats its `ChatState.project` — a stale UI copy must not write a moved chat
back — and the field only places a chat that is nowhere yet. Reading is the
same rule: `list` and `load` stamp each chat with the directory it came from,
so one moved by hand is in its new project.

`ChatRepository.sendPrompt` resolves the project as it resolves the model:
`_turnSettings` reads it from `projectOf` into `TurnSettings.project`, and
the backend sees it there. A draft answers for itself: nothing is on disk to
find, and its first turn can be sent before anything writes it.

A project name is a directory name, so `projectNameFrom` makes input safe
(the model writes paths into it) and `AppConfig.projectDir` refuses anything
not one segment — or one of `OfflineProject`'s paired-device names, which it
puts under `sync/offline/<device>/projects/` rather than `projects/` — every
project path going through it. That refusal is `isProjectDirName` — shape
alone, accepting the default's and built-ins' names since a chat can be in
one. `isProjectName` is that minus the names the app ships and the paired
devices', and is what names a user project: a directory that could not have
been created as a project is not listed, so a stray `.git` beside them is not
an empty project.
